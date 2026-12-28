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
    /// Non-nil while the shared player is playing an Al Shaarawy episode.
    @Published private(set) var podcastTitle: String?
    /// True only while the player is actually producing audio
    /// (`AVPlayer.timeControlStatus == .playing`), not when a play command has
    /// merely been issued. The transport icon is read from this, so it cannot
    /// announce playback before the device has started it.
    @Published private(set) var isPlaying = false
    /// True while the player has been told to play and is waiting on data
    /// (`timeControlStatus == .waitingToPlayAtSpecifiedRate`). Distinct from
    /// `isPlaying` on purpose: one is "loading", the other is "audible", and
    /// only the player gets to decide which.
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
    /// The transport's real state — `.paused`, `.waitingToPlayAtSpecifiedRate`
    /// or `.playing`. Observed once for the life of the engine rather than
    /// inferred from the last command we sent, which is what keeps both
    /// play/pause surfaces honest during a stall.
    private var timeControlObservation: NSKeyValueObservation?
    private var itemObservations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?

    /// Timing map for whatever is loaded, so `currentAyah` stays a pure lookup.
    private var ranges: [[Int]] = []
    /// Set while a seek has been published but not yet confirmed by a tick.
    /// Ticks and seeks both travel through a `Task` hop, so a position sampled
    /// *before* the seek can land *after* it and drag the labels and the ayah
    /// highlight back. While this is set, ticks that are nowhere near the
    /// target are dropped; the first one that agrees clears it.
    private var pendingSeekMs: Int?
    /// Identifies the newest seek. Targets can repeat (the lock screen fires
    /// the same position repeatedly), so a value comparison cannot tell a
    /// superseded completion from the current one.
    private var seekGeneration = 0
    /// One-shot position limit for "play a single ayah" or a verse range: when
    /// a tick reaches it the transport pauses instead of continuing past the
    /// requested end. Kept across a user pause so resuming stays inside the
    /// range; cleared by any manual transport action or new `play`.
    private var stopAtMs: Int?
    /// When set, reaching the end of a surah continues into the next one until
    /// `endChapter` / `endAyah` is reached, instead of walking the whole mushaf.
    private var playbackRange: PlaybackRange?
    /// Full passes still to play, counting the active one. When it hits zero
    /// at the ending verse, playback stops instead of starting another pass.
    private var rangePassesLeft = 0
    /// True while a verse range is armed on the loaded item (including while
    /// paused inside it).
    var isRangeActive: Bool { playbackRange != nil }
    /// True after the final pass of a range finished; the next Play restarts
    /// the range instead of resuming past its end. Cleared by a new play/seek.
    private(set) var isRangeComplete = false
    /// Set by `AppEnvironment` so lock-screen Play follows the same
    /// range-armed logic as the in-app transport controls.
    var remotePlayHandler: (() -> Void)?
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
        observeTimeControlStatus()

        // Spec §3.2: created exactly once, not re-added per track.
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            // The callback queue is main, but Swift cannot see that, so hop
            // explicitly rather than reaching into MainActor state unsafely.
            Task { @MainActor in self?.receive(time: time) }
        }
    }

    // MARK: - Transport state

    /// The player is the only authority on whether audio is moving. Every
    /// transport surface (pill, Now Playing, lock screen) reads the published
    /// projection of this, so they can never disagree with each other or with
    /// the device.
    private func observeTimeControlStatus() {
        timeControlObservation = player.observe(
            \.timeControlStatus, options: [.initial, .new]
        ) { [weak self] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor in self?.reflect(timeControlStatus: status) }
        }
    }

    private func reflect(timeControlStatus _: AVPlayer.TimeControlStatus) {
        // Re-read rather than trusting the delivered value: this runs a hop
        // later, so a synchronous command (`pauseTransport`) may already have
        // asserted a newer state, and applying the old one would leave a
        // spinner over a paused player. Reading the player is idempotent.
        let status = player.timeControlStatus
        // An errored item does not recover on its own; `errorMessage` owns the
        // transport until `retry()` replaces the item. Force the flags down so
        // a late `.waiting` cannot put a spinner behind the Retry row and make
        // the next tap pause instead of retry.
        guard errorMessage == nil else {
            isPlaying = false
            isBuffering = false
            // `presentError` does not touch the now-playing dictionary, so the
            // lock screen would keep the pre-error rate over a dead item.
            updateNowPlayingInfo()
            return
        }
        switch status {
        case .playing:
            isPlaying = true
            isBuffering = false
        case .waitingToPlayAtSpecifiedRate:
            isPlaying = false
            isBuffering = true
        case .paused:
            isPlaying = false
            isBuffering = false
        @unknown default:
            return
        }
        updateNowPlayingInfo()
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
        // Duration is an item-level fact, never stale, so it is learned even
        // while a seek guard is dropping positions. Without this a clamped
        // seek would leave the scrubber inert as well as the labels frozen.
        if tick.durationMs > 0 { durationMs = tick.durationMs }
        // A tick sampled before a seek can be delivered after it. Dropping the
        // ones that are nowhere near the published target is what stops the
        // scrubber and the ayah highlight from snapping back to the pre-seek
        // spot; the first tick that agrees with the target clears the guard.
        if let pending = pendingSeekMs {
            if abs(tick.positionMs - pending) > 500 { return }
            pendingSeekMs = nil
        }
        positionMs = tick.positionMs
        if !ranges.isEmpty {
            currentAyah = TimingLookup.ayah(atMs: tick.positionMs, in: ranges)
        }
        if let stopAtMs, tick.positionMs >= stopAtMs {
            if let range = playbackRange, rangePassesLeft > 1 {
                restartRange(range, passesLeft: rangePassesLeft - 1)
            } else {
                if playbackRange != nil { isRangeComplete = true }
                pauseTransport(clearLimits: true)
            }
            return
        }
        if isPlaying { errorMessage = nil }
    }

    // MARK: - Transport

    /// Load and start a chapter. `resolved` comes from `AudioSource`; the
    /// caller re-queues a download whose file vanished before calling this.
    func play(
        reciter: Int,
        chapter: Int,
        resolved: AudioSource.Resolved,
        atMs: Int = 0,
        stopAfterMs: Int? = nil,
        range: PlaybackRange? = nil,
        repetitions: Int = 1
    ) {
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
        stopAtMs = stopAfterMs
        playbackRange = range
        rangePassesLeft = range == nil ? 0 : max(1, repetitions)
        isRangeComplete = false

        let timings = loader.timings(reciter: reciter, chapter: chapter)
        self.reciterID = reciter
        self.chapter = chapter
        self.podcastTitle = loader.podcastTitle(reciter: reciter, chapter: chapter)
        self.errorMessage = nil
        self.ranges = timings?.ranges ?? []
        self.durationMs = timings?.durationMs ?? 0
        // The final surah of a range stops at the requested ending verse
        // instead of running on to the end of the surah.
        if let range, chapter == range.endChapter, stopAtMs == nil,
           self.ranges.indices.contains(range.endAyah - 1) {
            let verseRange = self.ranges[range.endAyah - 1]
            stopAtMs = max(verseRange[0] + 1, verseRange[1] - 120)
        }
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

        // Internal start offset: must not go through `seek(toMs:)`, which is
        // the *manual* seek path and clears the range that was just armed.
        if atMs > 0 { seekPlayback(toMs: atMs) }
    }

    func togglePlayPause() {
        guard let chapter, let reciterID else { return }
        // Buffering counts as "playing intent": the transport has already been
        // told to play and is waiting on data. Treating that as paused would
        // issue a second load and leave the user no way to stop a stalled
        // stream.
        if isPlaying || isBuffering {
            pauseTransport(clearLimits: false)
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
        pauseTransport(clearLimits: false)
    }

    /// Spec §3.3: zero-tolerance seeks, so the audio and the highlighted ayah
    /// move together instead of drifting by the player's default tolerance.
    ///
    /// The target is published before the seek is handed to AVPlayer: the
    /// scrubber clears its drag state the moment the gesture ends, and a
    /// position that only updates in the completion handler would flash back
    /// to the old spot until the seek finished. The next tick corrects it if
    /// the seek fails.
    func seek(toMs: Int) {
        guard chapter != nil else { return }
        // A manual seek replaces a one-shot ayah limit / range.
        stopAtMs = nil
        playbackRange = nil
        rangePassesLeft = 0
        isRangeComplete = false
        seekPlayback(toMs: toMs)
    }

    /// Moves the playhead without touching any active stop limit or range.
    /// Used by the manual `seek(toMs:)` after it has cleared them, and by
    /// `play`/`restartRange` to land on a range's first verse.
    private func seekPlayback(toMs: Int) {
        guard chapter != nil else { return }
        var target = max(0, toMs)
        if durationMs > 0 { target = min(target, durationMs) }

        positionMs = target
        if !ranges.isEmpty {
            currentAyah = TimingLookup.ayah(atMs: target, in: ranges)
        }
        // Set before handing the seek over, so a tick already in flight cannot
        // overwrite the target before the player has moved.
        pendingSeekMs = target
        // The card extrapolates elapsed time from the last snapshot, so a seek
        // has to republish it; otherwise the lock screen keeps counting from
        // the old position until the next transport change.
        updateNowPlayingInfo()

        let time = CMTime(seconds: Double(target) / 1000, preferredTimescale: 600)
        seekGeneration &+= 1
        let generation = seekGeneration
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                // A newer seek owns the guard now; this completion is history.
                guard let self, self.seekGeneration == generation else { return }
                // Read where the player actually landed. A finished seek can
                // still miss the target: the timings duration and the file's
                // own duration are not always identical, so a scrub to the
                // end (or `play(atMs:)` without timings) is clamped by
                // AVPlayer. No tick would ever confirm such a target, and the
                // transport would stay frozen on a position audio never
                // reached. Publish the real time instead.
                let seconds = self.player.currentTime().seconds
                let landed = (seconds.isFinite && seconds >= 0)
                    ? Int((seconds * 1000).rounded())
                    : target
                if !finished || abs(landed - target) > 500 {
                    self.pendingSeekMs = nil
                    self.apply(Tick(positionMs: landed, durationMs: self.durationMs))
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
        // Setting `rate` on a paused player *starts* it, so the pause case
        // must stay untouched. While playing or waiting the change has to go
        // through, or picking a speed during a stall would be forgotten by the
        // time audio resumes.
        if player.timeControlStatus != .paused {
            player.rate = Float(rate)
        }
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

    private func pauseTransport(clearLimits: Bool = true) {
        cancelSleepFade()
        if clearLimits {
            stopAtMs = nil
            playbackRange = nil
            rangePassesLeft = 0
        }
        player.pause()
        // Immediate, not left to KVO: pausing is synchronous, and the icon
        // should not lag the finger. KVO will confirm the same values.
        isPlaying = false
        isBuffering = false
        updateNowPlayingInfo()
    }

    private func resumeTransport() {
        cancelSleepFade()
        activateAudioSession()
        player.rate = Float(rate)
        // Deliberately no `isPlaying = true` here. That flag means "audible",
        // and only `timeControlStatus` can say so; setting it optimistically
        // is what made the transport show pause over a stream that had not
        // started. The KVO handler above flips it the moment audio moves.
        updateNowPlayingInfo()
    }

    private func jump(to next: Int, range: PlaybackRange? = nil, repetitions: Int = 1) {
        guard let reciterID else { return }
        let resolved = source.resolve(
            reciter: reciterID, chapter: next, manifest: downloads.manifest
        )
        play(
            reciter: reciterID,
            chapter: next,
            resolved: resolved,
            atMs: 0,
            range: range,
            repetitions: repetitions
        )
    }

    /// Starts the next full pass of a range from its first verse.
    private func restartRange(_ range: PlaybackRange, passesLeft: Int) {
        guard let reciterID else { return }
        let resolved = source.resolve(
            reciter: reciterID, chapter: range.startChapter, manifest: downloads.manifest
        )
        let startMs = loader.timings(reciter: reciterID, chapter: range.startChapter)
            .flatMap { TimingLookup.startMs(ofAyah: range.startAyah, in: $0.ranges) } ?? 0
        play(
            reciter: reciterID,
            chapter: range.startChapter,
            resolved: resolved,
            atMs: startMs,
            range: range,
            repetitions: passesLeft
        )
    }

    /// End of file: a range walks into its next surah, repeats from its first
    /// verse while passes remain, or stops — otherwise repeat the surah or
    /// walk on, wrapping 114 → 1 so the end of the mushaf starts a new pass.
    private func handleEnded() {
        guard let current = chapter else { return }
        if let range = playbackRange {
            if current >= range.endChapter {
                if rangePassesLeft > 1 {
                    restartRange(range, passesLeft: rangePassesLeft - 1)
                } else {
                    isRangeComplete = true
                    pauseTransport(clearLimits: true)
                }
            } else {
                jump(
                    to: PlaybackRules.nextChapter(after: current, chapterIDs: loader.chapterIDs),
                    range: range,
                    repetitions: rangePassesLeft
                )
            }
            return
        }
        if repeatMode == .chapter {
            seek(toMs: 0)
            resumeTransport()
        } else {
            jump(to: PlaybackRules.nextChapter(after: current, chapterIDs: loader.chapterIDs))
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
        pauseTransport(clearLimits: false)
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
        // Whatever was pending belonged to the item that just left, and its
        // in-flight completions must not publish a position against the next
        // one.
        pendingSeekMs = nil
        stopAtMs = nil
        playbackRange = nil
        rangePassesLeft = 0
        isRangeComplete = false
        seekGeneration &+= 1
    }

    private func observe(item: AVPlayerItem) {
        // `isPlaybackBufferEmpty` deliberately is not observed. It is true the
        // moment an item is created, even while paused, so wiring the spinner
        // to it showed "loading" over a track the user had not started. The
        // transport's real state comes from `timeControlStatus` above; the
        // item is observed only for failure.
        let status = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard observed.status == .failed else { return }
                self?.presentError(observed.error)
            }
        }
        itemObservations = [status]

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
        // `isPlaying` means audible, so a stream that is still waiting on data
        // is not playing — but it has already been told to play. Forwarding
        // this to `togglePlayPause()` would pause it, turning the lock-screen
        // Play button into a stop button while the lock screen shows Play.
        guard !isPlaying, !isBuffering else { return }
        if let remotePlayHandler {
            remotePlayHandler()
        } else {
            togglePlayPause()
        }
    }

    private func updateNowPlayingInfo() {
        guard let chapter, let surah = loader.surah(chapter) else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: surah.nameSimple,
            MPMediaItemPropertyArtist: currentReciter?.displayName ?? "",
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPNowPlayingInfoPropertyMediaType: MPMediaType.anyAudio.rawValue,
        ]
        // Without this the card is a blank square: the lock screen draws
        // nothing it was not handed, and this dictionary is the only channel.
        // Set on every update, not just on a track change — iOS rebuilds the
        // card from the current snapshot when playback resumes or the route
        // changes, and a dictionary that only ever carried artwork once would
        // come back empty in those cases.
        if let reciterID {
            info[MPMediaItemPropertyArtwork] = lockScreenArtwork(for: reciterID)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Artwork for the lock-screen card, built once per reciter and reused.
    ///
    /// `updateNowPlayingInfo` runs on every transport transition and every
    /// track start, so re-decoding a 784×1360 JPEG here would put that work on
    /// the main thread mid-playback. The image comes from `HeroImage` — the
    /// same asset policy and decode cache the pill and the full-screen hero
    /// use — so the card can never show a portrait the app itself would not.
    /// A reciter with no photo gets the app's own drawn fallback, never a
    /// blank card.
    ///
    /// Bounded at three entries: a decoded 784pt square is ~2.5 MB, and the
    /// eight reciters would otherwise pin ~20 MB of artwork for as long as the
    /// app lives. Three covers the current reciter plus an A/B comparison.
    private let lockScreenArtworkCache: NSCache<NSNumber, MPMediaItemArtwork> = {
        let cache = NSCache<NSNumber, MPMediaItemArtwork>()
        cache.countLimit = 3
        return cache
    }()

    private func lockScreenArtwork(for reciterID: Int) -> MPMediaItemArtwork {
        let key = NSNumber(value: reciterID)
        if let cached = lockScreenArtworkCache.object(forKey: key) {
            return cached
        }
        let image = HeroImage.lockScreenArtwork(reciterID: reciterID)
        // Decode once, here, so the card's request handler — which may run off
        // the main thread — never has to decode a 784pt JPEG mid-redraw.
        let prepared = image.preparingForDisplay() ?? image
        let artwork = MPMediaItemArtwork(boundsSize: prepared.size) { _ in prepared }
        lockScreenArtworkCache.setObject(artwork, forKey: key)
        return artwork
    }
}
