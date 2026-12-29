import Combine
import Foundation
import QuranCore
import UIKit

/// The object graph for the app, built once at launch.
///
/// It is the only place that knows how a *user action* becomes *playback*:
/// resolving the audio source, re-queueing a download whose file has vanished,
/// starting the engine, and recording where to resume. Screens talk to this
/// and to the objects it owns; they never assemble that behaviour themselves.
@MainActor
final class AppEnvironment: ObservableObject {

    // MARK: - Navigation

    enum Tab: String, CaseIterable, Identifiable {
        case home, reciters, mushaf, podcasts, quiz, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: return "Home"
            case .reciters: return "Reciters"
            case .mushaf: return "Mushaf"
            case .podcasts: return "Podcasts"
            case .quiz: return "Quiz"
            case .settings: return "Settings"
            }
        }

        /// Filled symbols, matching the system tab bar's selected treatment.
        /// The bar has no separate "selected" icon set: white versus secondary
        /// grey carries the state, exactly as it did before.
        var systemImage: String {
            switch self {
            case .home: return "house.fill"
            case .reciters: return "person.2.fill"
            case .mushaf: return "book.closed.fill"
            case .podcasts: return "radio.fill"
            case .quiz: return "gamecontroller.fill"
            case .settings: return "gearshape.fill"
            }
        }
    }

    /// Now Playing is a full-screen presentation (spec §4: it takes the whole
    /// screen). It is a named state rather than a bare `Bool` so the
    /// presentation surface has one owner and can grow later.
    enum Cover: Equatable {
        case nowPlaying
    }

    /// Home's Playback Settings: the verse stretch, reciter and repetition
    /// count the main transport plays. Kept on the environment rather than in
    /// the view so switching tabs or recreating Home never loses the setup,
    /// and so the pill/Now Playing play button can launch it after the
    /// dedicated Play range row was removed.
    struct RangeSettings: Equatable {
        var startChapter: Int
        var startAyah: Int
        var endChapter: Int
        var endAyah: Int
        var reciterID: Int
        var repetitions: Int
    }

    @Published var tab: Tab = .home
    /// Bumped when the pill taps the already-selected tab. `ContentView`
    /// observes its tab's counter and empties that tab's `NavigationPath`, so
    /// a second tap on the current destination returns to its root.
    @Published private(set) var tabPopRequests: [Tab: Int] = [:]
    @Published var cover: Cover?
    /// Shared chrome visibility: a double tap or a downward scroll hides the
    /// bottom bar and the top controls on every screen.
    @Published var chromeHidden = false
    /// Auto-hide state for the bottom pill. Kept separate from `chromeHidden`
    /// so the top controls are not taken away when the user simply pauses.
    @Published var pillHidden = false
    /// Bottom-bar configuration, owned here so switching tabs never resets
    /// whether the player is long or the navigation pill is long.
    @Published var barExpanded = false

    /// Home's configured verse range, reciter and repetition count.
    @Published var rangeSettings: RangeSettings
    /// Guess the Ayah's inclusive surah range, kept here so switching tabs
    /// never loses the selection the player chose.
    @Published var quizStartChapter: Int
    @Published var quizEndChapter: Int
    /// The range the loaded item was started with, if any.
    private var activeRange: RangeSettings?
    /// Set when Home's range settings change: the next Play from the main
    /// transport starts the freshly configured range instead of resuming the
    /// previous item.
    private var pendingRangeStart = false

    /// Synced Text (spec §7) is a sheet over Now Playing, so its presentation
    /// lives on the environment the same way the cover does.
    @Published private(set) var isReading = false

    // MARK: - Object graph

    let loader: QuranBundleLoader
    let downloadStore: DownloadStore
    let engine: PlaybackEngine
    let downloads: DownloadManager
    let history: HistoryRecorder
    let source: AudioSource

    @Published private(set) var settings: Settings

    private let settingsURL: URL
    private var backgroundObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    /// Fails only when the bundled dataset cannot be read, which the CI build
    /// refuses to package. `QuranApp` turns the failure into a readable
    /// error screen rather than a half-built shell of tabs.
    /// How long the app stays still before the bottom pill hides.
    private static let idleHideDelay: UInt64 = 5_000_000_000

    private var idleHideTask: Task<Void, Never>?

    /// Show the pill and restart the idle countdown. Called on any tap and on
    /// upward scrolling.
    func noteInteraction() {
        pillHidden = false
        idleHideTask?.cancel()
        idleHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.idleHideDelay)
            guard !Task.isCancelled else { return }
            self?.pillHidden = true
        }
    }

    func cancelIdleHide() {
        idleHideTask?.cancel()
        idleHideTask = nil
    }

    init() throws {
        let loader = try QuranBundleLoader(bundle: .main)
        let settingsURL = Storage.settingsURL
        let downloadStore = DownloadStore()
        let engine = PlaybackEngine(loader: loader, downloads: downloadStore)
        let downloads = DownloadManager(loader: loader, store: downloadStore)
        let history = HistoryRecorder(engine: engine)
        let source = AudioSource(loader: loader)

        let sanitized = SettingsStore.sanitized(
            SettingsStore.load(from: settingsURL),
            reciterIDs: loader.reciters.map(\.id),
            chapterIDs: loader.chapterIDs
        )

        self.loader = loader
        self.settingsURL = settingsURL
        self.downloadStore = downloadStore
        self.engine = engine
        self.downloads = downloads
        self.history = history
        self.source = source
        self.settings = sanitized

        let rangeChapter = sanitized.resumeChapter
        let rangeAyahCount = loader.surah(rangeChapter)?.versesCount ?? 1
        self.rangeSettings = RangeSettings(
            startChapter: rangeChapter,
            startAyah: 1,
            endChapter: rangeChapter,
            endAyah: rangeAyahCount,
            reciterID: loader.reciter(97) != nil ? 97 : sanitized.reciterID,
            repetitions: 1
        )
        self.quizStartChapter = 1
        self.quizEndChapter = max(1, loader.chapters.count)

        // Lock-screen Play must follow the same range-armed logic as the
        // in-app transport buttons.
        engine.remotePlayHandler = { [weak self] in self?.togglePlayback() }

        engine.setRate(sanitized.rate)
        engine.setRepeatMode(sanitized.repeatMode)
        // `SettingsStore.sanitized` has already dropped any deadline that
        // passed while the app was closed, so a non-nil deadline here is one
        // that is genuinely still pending and has to be re-armed (spec §3.4:
        // the sleep timer survives a relaunch).
        if let deadline = sanitized.sleepDeadline {
            let minutes = max(1, Int((deadline.timeIntervalSinceNow / 60).rounded(.up)))
            engine.startSleep(minutes: minutes)
        }

        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.persistResumePosition() }
        }

        // Every screen observes *this* object, not the three it owns.
        // `ObservableObject` does not nest: a change inside `engine` never
        // reaches a view observing `env`, so the mini-player reading
        // `engine.isPlaying` would sit still forever. Forwarding here means no
        // screen has to hold a second `@ObservedObject` and no view can
        // accidentally subscribe to the wrong one.
        forward(engine)
        forward(downloads)
        forward(history)
    }

    /// Relay another observable's invalidation onto this object's.
    ///
    /// The sink closure is not main-actor isolated while `self` is, so the
    /// send hops to the main actor explicitly rather than relying on the
    /// publisher's delivery queue happening to match the isolation domain.
    private func forward<O: ObservableObject>(_ observable: O)
        where O.ObjectWillChangePublisher == ObservableObjectPublisher {
        observable.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.objectWillChange.send() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Settings

    /// The only way screens may change settings: mutation is sanitised,
    /// persisted, and pushed to the engine in one place so a rate can never be
    /// live but forgotten on disk.
    func update(_ mutate: (inout Settings) -> Void) {
        var next = settings
        mutate(&next)
        settings = SettingsStore.sanitized(next,
                                           reciterIDs: loader.reciters.map(\.id),
                                           chapterIDs: loader.chapterIDs)
        engine.setRate(settings.rate)
        engine.setRepeatMode(settings.repeatMode)
        saveSettings()
    }

    private func saveSettings() {
        try? SettingsStore.save(settings, to: settingsURL)
    }

    func toggleFavorite(reciter id: Int) {
        update { settings in
            if settings.favoriteReciterIDs.contains(id) {
                settings.favoriteReciterIDs.removeAll { $0 == id }
            } else {
                settings.favoriteReciterIDs.append(id)
            }
        }
    }

    func isFavorite(reciter id: Int) -> Bool {
        settings.favoriteReciterIDs.contains(id)
    }

    // MARK: - Mushaf

    /// The Mushaf's A−/A+ control. Clamping lives in `SettingsStore` too, but
    /// doing it here as well means a held button cannot walk the value out of
    /// range and wait for a later sanitise pass to snap it back.
    func adjustMushafTextSize(by delta: Double) {
        update {
            $0.mushafTextSize = min(
                max($0.mushafTextSize + delta, SettingsStore.minimumMushafTextSize),
                SettingsStore.maximumMushafTextSize
            )
        }
    }

    /// Remembers where reading stopped. Called when the reader disappears
    /// rather than on every scroll tick: a file write per ayah would put disk
    /// I/O behind a gesture for no benefit.
    func recordMushafPosition(chapter: Int, ayah: Int) {
        guard chapter > 0, ayah > 0 else { return }
        guard settings.mushafChapter != chapter
            || settings.mushafAyah != ayah
            || !settings.hasOpenedMushaf
        else { return }
        update {
            $0.mushafChapter = chapter
            $0.mushafAyah = ayah
            $0.hasOpenedMushaf = true
        }
    }

    // MARK: - Playback

    /// Starts a surah for a reciter. This — not the engine — is the entry point
    /// every screen uses, because it is where a missing download is noticed
    /// and where the resume point is rewritten.
    func play(
        chapter: Int,
        reciter: Int? = nil,
        atMs: Int = 0,
        stopAfterMs: Int? = nil,
        range: PlaybackRange? = nil,
        repetitions: Int = 1
    ) {
        let reciterID = reciter ?? settings.reciterID
        let resolved = source.resolve(reciter: reciterID,
                                      chapter: chapter,
                                      manifest: downloadStore.manifest)

        // Spec §10: the manifest still says "downloaded" but the file is gone
        // or corrupt. The user already asked for this file, so re-queue it —
        // falling back to streaming is what happens *now*, and the download
        // happens again in the background rather than never.
        if case .stream = resolved,
           downloadStore.manifest.bytes(reciter: reciterID, chapter: chapter) != nil {
            // `AudioSource` has just deleted a file the manifest still claims.
            // `enqueue` refuses anything already marked downloaded, and the
            // manager caches that state from the manifest, so the stale record
            // must go first or this re-queue is a silent no-op.
            downloads.remove(reciter: reciterID, chapter: chapter)
            downloads.enqueue(reciter: reciterID, chapter: chapter)
        }

        engine.play(
            reciter: reciterID,
            chapter: chapter,
            resolved: resolved,
            atMs: atMs,
            stopAfterMs: stopAfterMs,
            range: range,
            repetitions: repetitions
        )

        // The engine reports an unavailable chapter itself. Nothing else may
        // change: switching the active reciter and rewriting the resume point
        // for a surah that never started would leave settings describing an
        // event that did not happen.
        if case .unavailable = resolved { return }

        if let range {
            activeRange = RangeSettings(
                startChapter: range.startChapter,
                startAyah: range.startAyah,
                endChapter: range.endChapter,
                endAyah: range.endAyah,
                reciterID: reciterID,
                repetitions: repetitions
            )
        } else {
            activeRange = nil
        }
        pendingRangeStart = false

        update { settings in
            settings.reciterID = reciterID
            settings.resumeChapter = chapter
            settings.resumeMs = 0
        }
    }

    /// Mutates Home's Playback Settings, clamped to valid surah/ayah bounds and
    /// kept ordered. Any change arms the next Play from the main transport.
    func updateRange(_ mutate: (inout RangeSettings) -> Void) {
        var next = rangeSettings
        mutate(&next)
        let maxChapter = loader.chapters.count
        next.startChapter = min(max(1, next.startChapter), maxChapter)
        next.endChapter = min(max(1, next.endChapter), maxChapter)
        let startCount = loader.surah(next.startChapter)?.versesCount ?? 1
        let endCount = loader.surah(next.endChapter)?.versesCount ?? 1
        next.startAyah = min(max(1, next.startAyah), startCount)
        next.endAyah = min(max(1, next.endAyah), endCount)
        if next.endChapter < next.startChapter
            || (next.endChapter == next.startChapter && next.endAyah < next.startAyah) {
            next.endChapter = next.startChapter
            next.endAyah = next.startAyah
        }
        next.repetitions = min(max(1, next.repetitions), 30)
        guard next != rangeSettings else { return }
        rangeSettings = next
        pendingRangeStart = true
    }

    /// Moves Guess the Ayah's surah range, keeping start at or before end:
    /// moving the start past the end drags the end with it and vice versa.
    func updateQuizRange(start: Int? = nil, end: Int? = nil) {
        let maxChapter = max(1, loader.chapters.count)
        var nextStart = quizStartChapter
        var nextEnd = quizEndChapter
        if let start { nextStart = min(max(1, start), maxChapter) }
        if let end { nextEnd = min(max(1, end), maxChapter) }
        if nextStart > nextEnd {
            if start != nil { nextEnd = nextStart } else { nextStart = nextEnd }
        }
        guard nextStart != quizStartChapter || nextEnd != quizEndChapter else { return }
        quizStartChapter = nextStart
        quizEndChapter = nextEnd
    }

    /// Starts the range configured in Home's Playback Settings.
    func playArmedRange() {
        let configured = rangeSettings
        let range = PlaybackRange(
            startChapter: configured.startChapter,
            startAyah: configured.startAyah,
            endChapter: configured.endChapter,
            endAyah: configured.endAyah
        )
        guard range.isValid else { return }
        play(
            range: range,
            reciter: configured.reciterID,
            repetitions: configured.repetitions
        )
    }

    /// The main transport's play/pause button (pill, Now Playing, lock screen).
    /// Pausing leaves the active range intact so Play resumes inside it; after
    /// the last pass the next Play starts the range again; after Home's range
    /// settings change, the next Play starts the new range.
    func togglePlayback() {
        if engine.isPlaying || engine.isBuffering {
            engine.togglePlayPause()
            return
        }
        if !engine.isLoaded || pendingRangeStart {
            playArmedRange()
            return
        }
        if let activeRange, activeRange == rangeSettings, engine.isRangeComplete {
            playArmedRange()
            return
        }
        engine.togglePlayPause()
    }

    /// Plays a continuous verse range with the requested reciter, starting at
    /// `startAyah` and stopping at the end of `endAyah` (the engine enforces
    /// the stop and walks across surahs when the range spans more than one).
    func play(range: PlaybackRange, reciter: Int, repetitions: Int = 1) {
        guard range.isValid else { return }
        let startMs = loader.timings(reciter: reciter, chapter: range.startChapter)
            .flatMap { TimingLookup.startMs(ofAyah: range.startAyah, in: $0.ranges) } ?? 0
        play(
            chapter: range.startChapter,
            reciter: reciter,
            atMs: startMs,
            range: range,
            repetitions: repetitions
        )
    }

    // `updateRange`, `playArmedRange` and `togglePlayback` live above, next
    // to the Playback entry points they dispatch to.

    /// Restores the last listening position (spec §3.6, `resumeChapter`).
    ///
    /// `settings.resumeMs` is a snapshot taken when the app entered the
    /// background, but audio keeps playing past that moment under
    /// `UIBackgroundModes: audio` — so a tap on the widget (or on Home's
    /// continue card) after ten more minutes of listening would restart at the
    /// position captured ten minutes ago. Whenever the engine is already on
    /// this surah with this reciter, its own position is the truth and the
    /// stored one is only the cold-launch fallback.
    func resumeLastPosition() {
        let stored = settings.resumeMs
        let live = engine.reciterID == settings.reciterID
            && engine.chapter == settings.resumeChapter
            ? engine.positionMs
            : stored
        play(chapter: settings.resumeChapter,
             reciter: settings.reciterID,
             atMs: live)
    }

    // MARK: - Sleep timer (spec §3.4, Home's "Timed Listening")

    /// The engine owns the countdown; settings own the *fact* that one was
    /// armed, which is the half that survives a relaunch. Writing the wall-clock
    /// deadline rather than the remaining minutes is what lets a fresh launch
    /// resume the same instant instead of restarting the full duration.
    func startSleep(minutes: Int) {
        guard minutes > 0 else { return }
        engine.startSleep(minutes: minutes)
        update {
            $0.sleepMinutes = minutes
            $0.sleepDeadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
        }
    }

    /// "Until time" is expressed as a duration so it reuses the one countdown
    /// path instead of teaching the engine a second way to count down.
    ///
    /// A clock time earlier than now means *tomorrow* — the picker can only
    /// choose hours and minutes, and "stop at 07:00" said at 23:00 is an
    /// instruction for the morning, not an error.
    func startSleep(until deadline: Date) {
        var deadline = deadline
        if deadline.timeIntervalSinceNow <= 0 {
            guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: deadline)
            else { return }
            deadline = tomorrow
        }
        let seconds = deadline.timeIntervalSinceNow
        guard seconds > 0 else { return }
        startSleep(minutes: max(1, Int((seconds / 60).rounded(.up))))
    }

    /// The repeat gesture goes through settings rather than straight to the
    /// engine: `update` pushes `settings.repeatMode` back into the engine on
    /// every write, so an engine-only toggle would be reverted by the very
    /// next settings change — changing the speed, or arming the sleep timer,
    /// would silently switch repeat off — and it could never outlive a
    /// relaunch.
    func toggleRepeat() {
        update { $0.repeatMode = $0.repeatMode == .off ? .chapter : .off }
    }

    func cancelSleep() {
        engine.cancelSleep()
        update {
            $0.sleepMinutes = nil
            $0.sleepDeadline = nil
        }
    }

    /// Asks the given tab's stack to pop back to its root. Only the matching
    /// stack reacts; other tabs keep the pages they already have.
    func requestPopToRoot(for tab: Tab) {
        tabPopRequests[tab, default: 0] += 1
    }

    /// Reading is a sheet *over* Now Playing, so arriving at Now Playing
    /// from anywhere — including from inside the sheet, via the
    /// mini-player — has to take that sheet down with it. Setting `cover`
    /// alone would no-op when the cover is already Now Playing.
    func openNowPlaying() {
        isReading = false
        cover = .nowPlaying
    }

    /// Leaves Now Playing. Presentation only: the engine keeps playing, so
    /// the mini-player is still there on the tab underneath. Clears
    /// `isReading` too, because not every exit goes through the reading
    /// sheet's own close button.
    func closeNowPlaying() {
        isReading = false
        cover = nil
    }

    // MARK: - Synced text (spec §7)

    func openReading() { isReading = true }
    func closeReading() { isReading = false }

    // MARK: - Private

    /// Captured on backgrounding rather than written on every tick: the
    /// position at suspension *is* the resume point, and writing four times a
    /// second would put a file write on the audio thread's heels.
    private func persistResumePosition() {
        guard let chapter = engine.chapter else { return }
        update { settings in
            settings.resumeChapter = chapter
            settings.resumeMs = engine.positionMs
        }
    }
}
