import Foundation

/// Reads the bundled `QuranData/` directory and serves it to the app.
///
/// This is the only object that knows where the JSON lives. Everything else
/// asks it for a surah, a translation line, or a timing map and never touches
/// a file path or a network call.
///
/// It is `@unchecked Sendable` for one reason: the timing, translation, and
/// word-segment caches are filled lazily on first access. All three are
/// guarded by `lock`, and every other stored property is immutable after
/// `init`.
public final class QuranBundleLoader: @unchecked Sendable {

    public enum LoadError: Error, Equatable, CustomStringConvertible {
        /// The directory exists but the named file is not in it.
        case fileMissing(String)

        public var description: String {
            switch self {
            case .fileMissing(let name):
                return "bundled data file missing: \(name)"
            }
        }
    }

    /// Where the JSON actually turned out to be. `locate(in:)` probes both
    /// layouts XcodeGen can produce, so this is captured rather than
    /// re-derived on every read.
    public let directory: URL

    public let chapters: [Surah]
    public let reciters: [Reciter]
    /// Ordered Al Shaarawy tafsir episodes. Kept out of `reciters` so the
    /// Quran catalogue, tests and synced-text logic stay untouched.
    public let podcastEpisodes: [PodcastEpisode]

    private let lock = NSLock()
    private let chapterByID: [Int: Surah]
    private let reciterByID: [Int: Reciter]
    private let versesByChapter: [Int: [String]]
    private var translationCache: [Int: [String]]?
    private var wordSegmentsCache: WordSegments??
    private var tajweedCache: [Int: [[TajweedSegment]]]??
    private var timingsByReciter: [Int: [Int: SurahTimings]] = [:]
    private var durationsByReciter: [Int: [Int: Int]] = [:]

    // MARK: - Discovery

    /// Finds the data directory inside a bundle resource URL.
    ///
    /// Two layouts are possible and neither can be verified without Xcode:
    /// a folder reference keeps the JSON under `QuranData/`, a group flattens
    /// it into the bundle root. Probing both costs two `stat` calls at launch
    /// and removes a class of "works in my head, blank screen on the phone"
    /// failure. Returns `nil` when the bundle has no data at all.
    public static func locate(in resourceURL: URL) -> URL? {
        var candidates = [
            resourceURL.appendingPathComponent("QuranData"),
            resourceURL.appendingPathComponent("Resources/QuranData"),
            resourceURL
        ]
        if resourceURL.lastPathComponent == "QuranData" {
            candidates.insert(resourceURL, at: 0)
        }
        for candidate in candidates where FileManager.default.fileExists(
            atPath: candidate.appendingPathComponent("chapters.json").path
        ) {
            return candidate
        }
        return nil
    }

    // MARK: - Loading

    public init(directory: URL) throws {
        self.directory = directory

        func read(_ name: String) throws -> Data {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else {
                throw LoadError.fileMissing(name)
            }
            return data
        }

        let chapters = try QuranDataSource.chapters(from: read("chapters.json"))
        self.chapters = chapters
        self.chapterByID = Dictionary(uniqueKeysWithValues: chapters.map { ($0.id, $0) })
        self.reciters = try QuranDataSource.reciters(from: read("reciters.json"))
        self.reciterByID = Dictionary(uniqueKeysWithValues: self.reciters.map { ($0.id, $0) })
        if let podcastData = try? read("podcasts.json"),
           let episodes = try? QuranDataSource.podcasts(from: podcastData) {
            self.podcastEpisodes = episodes
        } else {
            self.podcastEpisodes = []
        }
        self.versesByChapter = try QuranDataSource.verses(from: read("ayahs.json"))
        // Translation is decoded on first use: it is 0.8 MB that the app does
        // not need until Now Playing or Synced Text opens. Its presence is
        // still asserted now, so a short bundle fails at launch instead of
        // silently showing an empty meaning card.
        guard FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("translation.json").path
        ) else {
            throw LoadError.fileMissing("translation.json")
        }
    }

    /// Convenience for the app: bundle resources, then `locate`.
    public convenience init(bundle: Bundle) throws {
        let resourceURL = bundle.resourceURL ?? bundle.bundleURL
        guard let directory = Self.locate(in: resourceURL) else {
            throw LoadError.fileMissing("chapters.json")
        }
        try self.init(directory: directory)
    }

    // MARK: - Catalogue lookups

    public func surah(_ id: Int) -> Surah? {
        chapterByID[id]
    }

    public func reciter(_ id: Int) -> Reciter? {
        reciterByID[id]
    }

    /// Title of a podcast episode played through the shared engine.
    public func podcastTitle(reciter: Int, chapter: Int) -> String? {
        guard reciter == 200 else { return nil }
        return podcastEpisodes.first { $0.id == chapter }?.title
    }

    /// Ordered surah ids, for anything that must present 1...114 in mushaf
    /// order rather than dictionary order.
    public var chapterIDs: [Int] {
        chapters.map(\.id)
    }

    // MARK: - Text

    /// Uthmani text, **0-based**: `verses(chapter:)[0]` is ayah 1.
    public func verses(chapter: Int) -> [String] {
        versesByChapter[chapter] ?? []
    }

    /// English translation (Pickthall), 0-based like `verses(chapter:)`.
    public func translation(chapter: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        // `nil` means "not decoded yet"; an empty dictionary means "decoded
        // and genuinely has nothing", so a failed read is not retried forever.
        if let cached = translationCache { return cached[chapter] ?? [] }
        let decoded: [Int: [String]]
        if let data = try? Data(contentsOf: directory.appendingPathComponent("translation.json")),
           let values = try? QuranDataSource.verses(from: data) {
            decoded = values
        } else {
            decoded = [:]
        }
        translationCache = decoded
        return decoded[chapter] ?? []
    }

    /// Uthmani text with **1-based** ayah numbering, which is how every other
    /// module speaks (`TimingLookup` returns 1-based ayahs).
    /// Out of range yields `""` — a bad id must degrade, never trap.
    public func ayahText(chapter: Int, ayah: Int) -> String {
        let verses = self.verses(chapter: chapter)
        guard ayah >= 1, ayah <= verses.count else { return "" }
        return verses[ayah - 1]
    }

    // MARK: - Mushaf / tajweed

    /// One chapter's tajweed edition, 0-based like `verses(chapter:)`.
    ///
    /// `nil` means the bundled file is absent or unreadable, in which case the
    /// Mushaf falls back to `verses(chapter:)` and simply has no colours — the
    /// text stays complete. A chapter that exists in `ayahs.json` but not here
    /// also returns `nil` rather than a short array, so no reader can silently
    /// truncate a surah.
    public func tajweed(chapter: Int) -> [[TajweedSegment]]? {
        lock.lock()
        let cached = tajweedCache
        lock.unlock()
        if let cached { return cached?[chapter] }

        // Decoding 2.5 MB must not happen under `lock`: every other loader
        // call — timings, translations, word segments — queues behind it.
        // Two callers racing here both decode and one identical result is
        // discarded; that costs work, never correctness.
        let decoded = Self.loadTajweed(directory: directory)

        lock.lock()
        defer { lock.unlock() }
        if let cached = tajweedCache { return cached?[chapter] }
        tajweedCache = .some(decoded)
        return decoded[chapter]
    }

    /// Whether the tajweed edition is present at all. The Mushaf uses this to
    /// hide the colour toggle instead of offering a switch that does nothing.
    public var hasTajweed: Bool {
        lock.lock()
        let cached = tajweedCache
        lock.unlock()
        if let cached { return !(cached?.isEmpty ?? true) }
        let decoded = Self.loadTajweed(directory: directory)
        lock.lock()
        defer { lock.unlock() }
        if let cached = tajweedCache { return !(cached?.isEmpty ?? true) }
        tajweedCache = .some(decoded)
        return !decoded.isEmpty
    }

    private struct TajweedFile: Decodable {
        let rules: [String]
        let chapters: [String: [String]]
    }

    private static func loadTajweed(directory: URL) -> [Int: [[TajweedSegment]]] {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("tajweed.json")),
              let file = try? JSONDecoder().decode(TajweedFile.self, from: data)
        else { return [:] }

        var decoded: [Int: [[TajweedSegment]]] = [:]
        decoded.reserveCapacity(file.chapters.count)
        for (key, verses) in file.chapters {
            guard let chapter = Int(key) else { continue }
            decoded[chapter] = verses.map { Tajweed.segments(from: $0, rules: file.rules) }
        }
        return decoded
    }

    /// English translation line, 1-based. `""` when out of range.
    public func translationLine(chapter: Int, ayah: Int) -> String {
        let lines = translation(chapter: chapter)
        guard ayah >= 1, ayah <= lines.count else { return "" }
        return lines[ayah - 1]
    }

    // MARK: - Synced text

    /// Word boundaries for `chapter`, or `nil` when this reciter's segments
    /// are not bundled — the reading view then highlights the ayah only.
    ///
    /// Never throws and never truncates: an absent file, an unknown chapter,
    /// and a reciter other than the bundled one all return `nil`, and a
    /// present chapter returns exactly the ayahs the file holds.
    public func wordSegments(reciter: Int, chapter: Int) -> [[[Double]]]? {
        guard let store = wordSegmentsStore(), store.reciter == reciter else { return nil }
        return store.chapters[chapter]
    }

    /// The reciter whose segments ship in the bundle, or `nil` when the file
    /// is absent — the UI's signal that word highlight is unavailable for
    /// every reciter, not just the one being played.
    public var wordSegmentsReciterID: Int? {
        wordSegmentsStore()?.reciter
    }

    // MARK: - Audio

    /// Timing map for one surah under one reciter, loaded on demand and
    /// cached for the life of the process. Returns `nil` for an unknown
    /// reciter or a surah with no timings.
    public func timings(reciter: Int, chapter: Int) -> SurahTimings? {
        lock.lock()
        defer { lock.unlock() }
        return timingsLocked(reciter: reciter)[chapter]
    }

    /// Absolute streaming URL for one surah, or `nil` when there is none.
    public func audioURL(reciter: Int, chapter: Int) -> URL? {
        guard let raw = timings(reciter: reciter, chapter: chapter)?.audioURL else { return nil }
        return URL(string: raw)
    }

    /// Every surah's duration under one reciter, in **milliseconds**,
    /// computed as `end - start` of the timing map. The upstream `duration`
    /// field is negative on many ayahs and is never read (spec 2.1).
    public func durationsMsByChapter(reciter: Int) -> [Int: Int] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = durationsByReciter[reciter] { return cached }
        let all = timingsLocked(reciter: reciter)
        guard !all.isEmpty else { return [:] }
        let out = all.mapValues(\.durationMs)
        durationsByReciter[reciter] = out
        return out
    }

    /// Length of the whole mushaf under one reciter, in milliseconds.
    /// This is the default khatma target: one full recitation.
    public func totalDurationMs(reciter: Int) -> Int {
        durationsMsByChapter(reciter: reciter).values.reduce(0, +)
    }

    // MARK: - Private

    /// Lazy decode of `segments.json`, cached for the life of the process and
    /// serialised by `lock`. The cache is a double optional because it has
    /// three states: `nil` means "not read yet", `.some(nil)` means "read, and
    /// the file is absent or corrupt", and `.some(.some(x))` is the decoded
    /// file. Without the second level a bundle with no `segments.json` would
    /// be re-read from disk on every ayah for the life of the process.
    ///
    /// Returns `nil` rather than throwing because missing word timing degrades
    /// the reading view to ayah-level highlight; it is not a load failure.
    private func wordSegmentsStore() -> WordSegments? {
        lock.lock()
        let cached = wordSegmentsCache
        lock.unlock()
        if let cached { return cached }

        // Decode outside the lock: `segments.json` is the largest file in
        // the bundle, and holding `lock` through the read would stall every
        // other loader call — ayah text, timings, translations — behind one
        // word-timing decode. Two callers racing here both decode and one
        // identical result is discarded: the race costs work, never
        // correctness.
        let decoded = (try? Data(contentsOf: directory.appendingPathComponent("segments.json")))
            .flatMap { try? QuranDataSource.segments(from: $0) }

        lock.lock()
        defer { lock.unlock() }
        if let cached = wordSegmentsCache { return cached }
        wordSegmentsCache = .some(decoded)
        return decoded
    }

    /// Must be called with `lock` held.
    private func timingsLocked(reciter: Int) -> [Int: SurahTimings] {
        if let cached = timingsByReciter[reciter] { return cached }
        let url = directory
            .appendingPathComponent("timings")
            .appendingPathComponent("recitation-\(reciter).json")
        let loaded: [Int: SurahTimings]
        if let data = try? Data(contentsOf: url),
           let decoded = try? QuranDataSource.reciterTimings(from: data) {
            loaded = decoded
        } else {
            loaded = [:]
        }
        timingsByReciter[reciter] = loaded
        return loaded
    }
}
