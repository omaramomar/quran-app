import AVFoundation
import Combine
import Foundation
import MediaPlayer
import QuranCore

/// Owns the single `AVPlayer`. Nothing else in the app reads it.
///
/// Spec §3.2 requires one shared audio position stream driving the elapsed
/// label, the mini-player bar and the highlighted ayah. This is where that
/// stream is born: AVPlayer's periodic time observer is the **only** call to
/// `currentTime()` in the app. It yields into a single `AsyncStream<Tick>`
/// which this object consumes immediately and republishes as `@Published`
/// properties. Every view observes those properties, so there is one reader of
/// the player and one source of truth for the position — the stream, projected.
///
/// `@MainActor` rather than internal locking: all mutation happens on the main
/// actor, so the published state cannot tear between ticks.
///
/// The engine is created once at launch and lives for the life of the process,
/// so there is no `deinit` teardown — tearing down a player that is still
/// driving a remote-command handler would be worse than leaking it.
@MainActor
final class PlaybackEngine: ObservableObject {

    /// One position sample, as produced by the periodic time observer.
    struct Tick: Equatable {
        let positionMs: Int
        let durationMs: Int
    }

    // MARK: - Published state

    @Published private(set) var reciterID: Int?
    @Published private(set) var chapter: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var positionMs = 0
    @Published private(set) var durationMs = 0
    /// 1-based ayah derived from `positionMs`. The search itself is the
    /// Linux-tested `TimingLookup`, so this is a projection, not new logic.
    @Published private(set) var currentAyah = 1
    /// Non-nil means the transport is showing an inline `Retry` (spec §10).
    @Published private(set) var errorMessage: String?
    @Published private(set) var rate: Double = PlaybackRules.defaultRate
    @Published private(set) var repeatMode: RepeatMode = .off
    /// Milliseconds left on the Timed Listening timer, `nil` when off.
    @Published private(set) var sleepRemainingMs: Int?

    var isLoaded: Bool { chapter != nil }

    var currentReciter: Reciter? {
        guard let reciterID else { return nil }
        return loader.reciter(reciterID)
    }

    var currentSurah: Surah? {
        guard let chapter else { return nil }
        return loader.surah(chapter)
    }

    /// 0…1, for the scrubber and the mini-player bar.
    var progress: Double {
        guard durationMs > 0 else { return 0 }
        return min(max(Double(positionMs) / Double(durationMs), 0), 1)
    }

    // MARK: - Dependencies

    private let loader: QuranBundleLoader
    private let downloads: DownloadStore
    private let source: AudioSource

    // MARK: - Player

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var itemObservations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?

    /// Timing map for whatever is loaded, so `currentAyah` stays a pure lookup.
    private var ranges: [[Int]] = []
    private var sleepTimer: Timer?
    private var sleepDeadline: Date?
    private var fadeTimer: Timer?
    private var fadeStep = 0
    /// Spec §3.4: the sleep timer ramps down over two seconds before pausing.
    private static let fadeSteps = 20
    private static let fadeInterval = 0.1

    // MARK: - The single stream

    private let tickStream: AsyncStream<Tick>
    private var tickContinuation: AsyncStream<Tick>.Continuation?
    private var tickTask: Task<Void, Never>?

    init(loader: QuranBundleLoader, downloads: DownloadStore) {
        self.loader = loader
        self.downloads = downloads
        self.source = AudioSource(loader: loader)

        var continuation: AsyncStream<Tick>.Continuation?
        self.tickStream = AsyncStream<Tick>(bufferingPolicy: .bufferingNewest(1)) { continuation = $0 }
        self.tickContinuation = continuation

        configureRemoteCommands()
        startTicking()

        // Spec §3.2: created exactly once, not re-added per track.
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            // The callback queue is main, but Swift cannot see that, so hop
            // explicitly rather than reaching into MainActor state unsafely.
            Task { @MainActor in self?.receive(time: time) }
        }
    }

    // MARK: - Stream plumbing

    /// AVPlayer → stream. The only place `currentTime()` is read.
    private func receive(time: CMTime) {
        let seconds = time.seconds
        guard seconds.isFinite, seconds >= 0, seconds < 1_000_000 else { return }

        let durationSeconds = player.currentItem?.duration.seconds ?? 0
        let durationMs: Int
        if durationSeconds.isFinite, durationSeconds > 0, durationSeconds < 1_000_000 {
            durationMs = Int((durationSeconds * 1000).rounded())
        } else {
            durationMs = 0
        }

        tickContinuation?.yield(
            Tick(positionMs: Int((seconds * 1000).rounded()), durationMs: durationMs)
        )
    }

    /// Stream → `@Published`. This is the stream's only consumer, which is
    /// what makes a single-consumer `AsyncStream` the right shape: every other
    /// component subscribes to the projection instead.
    private func startTicking() {
        let stream = tickStream
        tickTask = Task { [weak self] in
            for await tick in stream {
                if Task.isCancelled { break }
                guard let self else { break }
                self.apply(tick)
            }
        }
    }

    private func apply(_ tick: Tick) {
        guard chapter != nil else { return }
        positionMs = tick.positionMs
        if tick.durationMs > 0 { durationMs = tick.durationMs }
        if !ranges.isEmpty {
            currentAyah = TimingLookup.ayah(atMs: tick.positionMs, in: ranges)
        }
        if isPlaying { errorMessage = nil }
    }

    // MARK: - Transport

    /// Load and start a chapter. `resolved` comes from `AudioSource`; the
    /// caller re-queues a download whose file vanished before calling this.
    func play(reciter: Int, chapter: Int, resolved: AudioSource.Resolved, atMs: Int = 0) {
        let url: URL
        switch resolved {
        case .local(let localURL), .stream(let localURL):
            url = localURL
        case .unavailable(let reason):
            errorMessage = reason
            return
        }

        tearDownCurrentItem()
        cancelSleepFade()

        let timings = loader.timings(reciter: reciter, chapter: chapter)
        self.reciterID = reciter
        self.chapter = chapter
        self.errorMessage = nil
        self.ranges = timings?.ranges ?? []
        self.durationMs = timings?.durationMs ?? 0
        self.positionMs = max(0, atMs)
        self.currentAyah = ranges.isEmpty ? 1 : TimingLookup.ayah(atMs: atMs, in: ranges)

        // Spec §9: the widgets show the last surah and reciter played.
        // It lives here rather than in `AppEnvironment.play` because `jump(to:)`
        // and `retry()` reach this method without going through the environment,
        // and it is one call per chapter start rather than one per position tick.
        WidgetBridge.record(chapterID: chapter, reciterID: reciter)

        let item = AVPlayerItem(url: url)
        observe(item: item)
        player.replaceCurrentItem(with: item)

        // A play *command*, not just a flag. `tearDownCurrentItem` paused the
        // player above, and nothing else below writes `rate`, so without this
        // the transport reports playing while silent. This used to work only
        // by accident: `AppEnvironment.play` calls `update { }` afterwards,
        // which reaches `setRate`, but `jump(to:)` (next/previous, end of
        // surah) and `retry()` have no such follow-up.
        resumeTransport()

        if atMs > 0 { seek(toMs: atMs) }
    }

    func togglePlayPause() {
        guard let chapter, let reciterID else { return }
        if isPlaying {
            pauseTransport()
            return
        }
        if errorMessage != nil {
            // A failed item cannot be resumed. `presentError` keeps it in
            // place so the position survives, which would otherwise land us
            // in the branch below: setting `rate` on an item that will never
            // play again, reporting "playing" in silence. Start over instead
            // of shipping a play button that lies.
            retry()
            return
        }
        if player.currentItem == nil {
            // Nothing has loaded yet, so this is the one moment re-resolving
            // matters: a chapter picked up cold uses a file that has been
            // downloaded since it was last open.
            let resolved = source.resolve(
                reciter: reciterID, chapter: chapter, manifest: downloads.manifest
            )
            play(reciter: reciterID, chapter: chapter, resolved: resolved, atMs: positionMs)
        } else {
            resumeTransport()
        }
    }

    func pause() {
        guard chapter != nil else { return }
        pauseTransport()
    }

    /// Spec §3.3: zero-tolerance seeks, so the audio and the highlighted ayah
    /// move together instead of drifting by the player's default tolerance.
    func seek(toMs: Int) {
        guard chapter != nil else { return }
        var target = max(0, toMs)
        if durationMs > 0 { target = min(target, durationMs) }

        let time = CMTime(seconds: Double(target) / 1000, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.positionMs = target
                if !self.ranges.isEmpty {
                    self.currentAyah = TimingLookup.ayah(atMs: target, in: self.ranges)
                }
            }
        }
    }

    func scrub(toProgress value: Double) {
        guard durationMs > 0 else { return }
        seek(toMs: Int(Double(durationMs) * min(max(value, 0), 1)))
    }

    // MARK: - Transport row (spec §6)

    /// Positions 1 and 5: previous/next track, which here means previous/next
    /// surah.
    func skipToPrevious() {
        guard chapter != nil else { return }
        jump(to: PlaybackRules.previousChapter(before: chapter ?? 1, chapterIDs: loader.chapterIDs))
    }

    func skipToNext() {
        guard chapter != nil else { return }
        jump(to: PlaybackRules.nextChapter(after: chapter ?? 1, chapterIDs: loader.chapterIDs))
    }

    /// Positions 2 and 4... rewind/forward 15 seconds.
    func rewind15() { seek(toMs: positionMs - 15_000) }
    func forward15() { seek(toMs: positionMs + 15_000) }

    /// Restore-only: the gesture is `AppEnvironment.toggleRepeat`, which is
    /// the version that persists. Writing here directly would be reverted by
    /// the next settings push, which calls this.
    func setRepeatMode(_ mode: RepeatMode) {
        repeatMode = mode
    }

    func setRate(_ newRate: Double) {
        rate = PlaybackRules.sanitized(rate: newRate)
        if isPlaying { player.rate = Float(rate) }
    }

    func retry() {
        guard let chapter, let reciterID else { return }
        errorMessage = nil
        let resolved = source.resolve(
            reciter: reciterID, chapter: chapter, manifest: downloads.manifest
        )
        play(reciter: reciterID, chapter: chapter, resolved: resolved, atMs: positionMs)
    }

    // MARK: - Sleep timer (Timed Listening)

    func startSleep(minutes: Int) {
        guard minutes > 0 else { return }
        // Re-arming means the user is still awake and wants more time, so any
        // ramp already running on its way to pausing them is cancelled.
        cancelSleepFade()
        let deadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepDeadline = deadline
        sleepRemainingMs = minutes * 60 * 1000

        sleepTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickSleep() }
        }
        RunLoop.main.add(timer, forMode: .common)
        sleepTimer = timer
    }

    func cancelSleep() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepDeadline = nil
        sleepRemainingMs = nil
    }

    // MARK: - Private transport

    private func pauseTransport() {
        cancelSleepFade()
        player.pause()
        isPlaying = false
        updateNowPlayingInfo()
    }

    private func resumeTransport() {
        cancelSleepFade()
        activateAudioSession()
        player.rate = Float(rate)
        isPlaying = true
        updateNowPlayingInfo()
    }

    private func jump(to next: Int) {
        guard let reciterID else { return }
        let resolved = source.resolve(
            reciter: reciterID, chapter: next, manifest: downloads.manifest
        )
        play(reciter: reciterID, chapter: next, resolved: resolved, atMs: 0)
    }

    /// End of file: repeat the surah, or walk on — wrapping 114 → 1 so the end
    /// of the mushaf starts a new pass instead of stopping dead.
    private func handleEnded() {
        guard chapter != nil else { return }
        if repeatMode == .chapter {
            seek(toMs: 0)
            resumeTransport()
        } else {
            jump(to: PlaybackRules.nextChapter(after: chapter ?? 1, chapterIDs: loader.chapterIDs))
        }
    }

    private func tickSleep() {
        guard let sleepDeadline else {
            cancelSleep()
            return
        }
        let remaining = sleepDeadline.timeIntervalSinceNow
        guard remaining > 0 else {
            cancelSleep()
            beginSleepFade()
            return
        }
        sleepRemainingMs = Int(remaining * 1000)
    }

    /// Spec §3.4: the timer fires → *fade* then pause. Cutting dead mid-ayah is
    /// audible and unpleasant; a two-second linear ramp to silence then pause
    /// reads as the recitation simply coming to an end.
    /// The ramp itself lives on an instance property rather than a local
    /// captured by the timer, because the timer's block is `@Sendable` and
    /// non-isolated while this class is not — capturing a local declared here
    /// would be a data race the compiler only warns about in Swift 5 mode.
    private func beginSleepFade() {
        fadeTimer?.invalidate()
        fadeStep = 0
        let timer = Timer(timeInterval: Self.fadeInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.stepSleepFade() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    private func stepSleepFade() {
        fadeStep += 1
        if fadeStep >= Self.fadeSteps {
            endSleepFade()
        } else {
            player.volume = 1 - Float(fadeStep) / Float(Self.fadeSteps)
        }
    }

    /// The ramp ran to silence: restore level and stop playback.
    private func endSleepFade() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        player.volume = 1
        pauseTransport()
    }

    /// A running fade must never pause audio the user just started, and must
    /// never leave the player quiet afterwards.
    private func cancelSleepFade() {
        guard fadeTimer != nil else { return }
        fadeTimer?.invalidate()
        fadeTimer = nil
        player.volume = 1
    }

    // MARK: - Item observation

    private func tearDownCurrentItem() {
        itemObservations.forEach { $0.invalidate() }
        itemObservations = []
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        endObserver = nil
        failureObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        ranges = []
    }

    private func observe(item: AVPlayerItem) {
        // Drives the buffering indicator. Reading the current value once
        // matters: KVO only fires on *change*, and `isPlaybackBufferEmpty` can
        // already be true before the observation is installed, which would
        // leave a spinner stuck on forever.
        isBuffering = item.isPlaybackBufferEmpty

        let buffering = item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self, self.chapter != nil else { return }
                self.isBuffering = observed.isPlaybackBufferEmpty
            }
        }
        let status = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard observed.status == .failed else { return }
                self?.presentError(observed.error)
            }
        }
        itemObservations = [buffering, status]

        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.presentError(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleEnded() }
        }
    }

    /// Spec §10: keep the position, show an inline `Retry`, never reset.
    private func presentError(_ error: Error?) {
        let nsError = error as NSError?
        let offline = nsError?.domain == NSURLErrorDomain && [
            NSURLErrorNotConnectedToInternet,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorTimedOut,
        ].contains(nsError?.code ?? 0)

        errorMessage = offline
            ? "You're offline. This surah isn't downloaded."
            : "Couldn't play this surah."
        isBuffering = false
        isPlaying = false
    }

    // MARK: - Audio session

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        // Spec §3.4: audio keeps playing with the screen locked, which is also
        // what gives the lock-screen card for free.
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    // MARK: - Lock screen (spec §3.4)

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playFromRemoteCommand() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipToNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipToPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let milliseconds = Int(event.positionTime * 1000)
            Task { @MainActor in self?.seek(toMs: milliseconds) }
            return .success
        }
    }

    private func playFromRemoteCommand() {
        guard isLoaded else { return }
        if !isPlaying { togglePlayPause() }
    }

    private func updateNowPlayingInfo() {
        guard let chapter, let surah = loader.surah(chapter) else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: surah.nameSimple,
            MPMediaItemPropertyArtist: currentReciter?.displayName ?? "",
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPNowPlayingInfoPropertyMediaType: MPMediaType.anyAudio.rawValue,
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
