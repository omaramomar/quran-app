import Foundation

/// What the user chose, persisted as a single JSON file.
///
/// `UserDefaults` would work, but a file round-trips in tests on Linux with no
/// suite-name surprises, is trivially inspectable when a sideloaded build
/// misbehaves, and cannot inherit values from another app on the device.
public struct Settings: Codable, Equatable, Sendable {
    /// Selected reciter. `0` means "not chosen yet" — the app resolves it
    /// against the reciters actually present in the bundle.
    public var reciterID: Int
    /// One of `PlaybackRules.rates`.
    public var rate: Double
    public var repeatMode: RepeatMode
    /// Arabic font size for Synced Text, in points (spec 5.2 / §7 `AA`).
    public var textSize: Double
    /// Arabic font size for the Mushaf tab, in points. Separate from
    /// `textSize` because the two screens have different jobs: Synced Text
    /// follows one recitation a line at a time, while a mushaf page is read
    /// continuously and wants a larger, calmer size by default.
    public var mushafTextSize: Double
    /// Colour the Mushaf by tajweed rule. Off means one ink, which some
    /// readers prefer for long reading sessions.
    public var mushafTajweed: Bool
    /// Show the translation under the Arabic of each surah in the Mushaf.
    public var mushafTranslation: Bool
    /// Where the Mushaf reader reopens. Unlike `resumeChapter` this is about
    /// reading, not listening, so the two never fight over one position.
    public var mushafChapter: Int
    public var mushafAyah: Int
    /// Whether the Mushaf has ever been opened, so the index can offer
    /// "Continue" (even at 1:1) instead of "Start" on every fresh launch.
    public var hasOpenedMushaf: Bool
    /// Timed Listening: `nil` is off. Stage 4 adds "until time".
    public var sleepMinutes: Int?
    /// Absolute deadline so a timer survives relaunch (spec 10).
    public var sleepDeadline: Date?
    /// Where to resume after a relaunch. The app restores these and does
    /// **not** autoplay (spec 10).
    public var resumeChapter: Int
    public var resumeMs: Int
    /// Reciters the user has hearted. A *filter* on the Reciters screen, never
    /// a screen of its own (spec 4) — so it belongs with the rest of the
    /// persisted user intent rather than in a side store of its own.
    public var favoriteReciterIDs: [Int]
    /// Khatma target in seconds. `nil` means "not chosen", which resolves to
    /// the active reciter's full mushaf duration at read time — so a fresh
    /// install shows a sensible percentage before the user has configured
    /// anything.
    public var khatmaTargetSeconds: Int?

    public init(reciterID: Int = 0,
                rate: Double = 1.0,
                repeatMode: RepeatMode = .off,
                textSize: Double = SettingsStore.defaultTextSize,
                mushafTextSize: Double = SettingsStore.defaultMushafTextSize,
                mushafTajweed: Bool = true,
                mushafTranslation: Bool = false,
                mushafChapter: Int = 1,
                mushafAyah: Int = 1,
                hasOpenedMushaf: Bool = false,
                sleepMinutes: Int? = nil,
                sleepDeadline: Date? = nil,
                resumeChapter: Int = 1,
                resumeMs: Int = 0,
                favoriteReciterIDs: [Int] = [],
                khatmaTargetSeconds: Int? = nil) {
        self.reciterID = reciterID
        self.rate = rate
        self.repeatMode = repeatMode
        self.textSize = textSize
        self.mushafTextSize = mushafTextSize
        self.mushafTajweed = mushafTajweed
        self.mushafTranslation = mushafTranslation
        self.mushafChapter = mushafChapter
        self.mushafAyah = mushafAyah
        self.hasOpenedMushaf = hasOpenedMushaf
        self.sleepMinutes = sleepMinutes
        self.sleepDeadline = sleepDeadline
        self.resumeChapter = resumeChapter
        self.resumeMs = resumeMs
        self.favoriteReciterIDs = favoriteReciterIDs
        self.khatmaTargetSeconds = khatmaTargetSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case reciterID, rate, repeatMode, textSize
        case mushafTextSize, mushafTajweed, mushafTranslation
        case mushafChapter, mushafAyah, hasOpenedMushaf
        case sleepMinutes, sleepDeadline, resumeChapter, resumeMs
        case favoriteReciterIDs, khatmaTargetSeconds
    }

    /// Hand-written so a settings file written before the Mushaf existed still
    /// decodes. `SettingsStore.load` treats a decode failure as "start from
    /// defaults", which would silently throw away a reciter choice, a khatma
    /// goal and listening history preferences the moment this version first
    /// launched. Every Mushaf key therefore has a default on read.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        reciterID = try values.decode(Int.self, forKey: .reciterID)
        rate = try values.decode(Double.self, forKey: .rate)
        repeatMode = try values.decode(RepeatMode.self, forKey: .repeatMode)
        textSize = try values.decode(Double.self, forKey: .textSize)
        mushafTextSize = try values.decodeIfPresent(Double.self, forKey: .mushafTextSize)
            ?? SettingsStore.defaultMushafTextSize
        mushafTajweed = try values.decodeIfPresent(Bool.self, forKey: .mushafTajweed) ?? true
        mushafTranslation = try values.decodeIfPresent(Bool.self, forKey: .mushafTranslation) ?? false
        mushafChapter = try values.decodeIfPresent(Int.self, forKey: .mushafChapter) ?? 1
        mushafAyah = try values.decodeIfPresent(Int.self, forKey: .mushafAyah) ?? 1
        hasOpenedMushaf = try values.decodeIfPresent(Bool.self, forKey: .hasOpenedMushaf) ?? false
        sleepMinutes = try values.decodeIfPresent(Int.self, forKey: .sleepMinutes)
        sleepDeadline = try values.decodeIfPresent(Date.self, forKey: .sleepDeadline)
        resumeChapter = try values.decode(Int.self, forKey: .resumeChapter)
        resumeMs = try values.decode(Int.self, forKey: .resumeMs)
        favoriteReciterIDs = try values.decode([Int].self, forKey: .favoriteReciterIDs)
        khatmaTargetSeconds = try values.decodeIfPresent(Int.self, forKey: .khatmaTargetSeconds)
    }
}

/// Repeat is deliberately `off | chapter` for now. `ayahRange` needs the
/// Synced Text selection UI (stage 3) — a mode with no way to set it would be
/// a dead control.
public enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off
    case chapter
}

public enum SettingsStore {

    public static let fileName = "settings.json"
    public static let defaultTextSize: Double = 26
    public static let minimumTextSize: Double = 18
    public static let maximumTextSize: Double = 44

    public static let defaultMushafTextSize: Double = 30
    public static let minimumMushafTextSize: Double = 22
    public static let maximumMushafTextSize: Double = 56

    /// The Mushaf's A−/A+ step. Two points matches Synced Text's control, but
    /// the Mushaf's range is wider because a full page of Uthmani script is
    /// read at a glance rather than line by line.
    public static let mushafTextSizeStep: Double = 2

    public static let `default` = Settings()

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Never throws: a missing, empty, or corrupted file all mean "start from
    /// defaults". A settings file that could take the app down at launch would
    /// be worse than losing a choice.
    public static func load(from url: URL) -> Settings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? makeDecoder().decode(Settings.self, from: data)
        else { return SettingsStore.default }
        return settings
    }

    public static func save(_ settings: Settings, to url: URL) throws {
        let data = try makeEncoder().encode(settings)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Repairs stored settings against what the bundle actually contains.
    ///
    /// Reciter ids come and go (recitation 8 was dropped for 404ing on every
    /// chapter), chapters can be missing from a partial bundle, and a rate can
    /// arrive from an older build. Nothing here is theoretical: an unresolved
    /// reciter id is exactly how an app ends up silent with no error.
    public static func sanitized(_ settings: Settings,
                                 reciterIDs: [Int],
                                 chapterIDs: [Int]) -> Settings {
        var out = settings

        if !reciterIDs.isEmpty && !reciterIDs.contains(out.reciterID) {
            out.reciterID = reciterIDs[0]
        }

        out.rate = PlaybackRules.sanitized(rate: out.rate)
        out.textSize = min(max(out.textSize, minimumTextSize), maximumTextSize)
        out.mushafTextSize = min(max(out.mushafTextSize, minimumMushafTextSize),
                                 maximumMushafTextSize)

        if chapterIDs.isEmpty {
            out.resumeChapter = max(1, out.resumeChapter)
            out.mushafChapter = max(1, out.mushafChapter)
        } else {
            if !chapterIDs.contains(out.resumeChapter) {
                out.resumeChapter = chapterIDs[0]
            }
            if !chapterIDs.contains(out.mushafChapter) {
                out.mushafChapter = chapterIDs[0]
            }
        }
        out.resumeMs = max(0, out.resumeMs)
        out.mushafAyah = max(1, out.mushafAyah)

        // A heart for a reciter that is no longer in the bundle would render a
        // segment counting a row that cannot be shown, so it is dropped — but
        // only when the id list is actually known; an empty list means "the
        // bundle could not be read", not "everything is invalid".
        var favorites = Array(Set(out.favoriteReciterIDs))
        if !reciterIDs.isEmpty {
            favorites = favorites.filter { reciterIDs.contains($0) }
        }
        out.favoriteReciterIDs = favorites.sorted()

        if let minutes = out.sleepMinutes, minutes <= 0 {
            out.sleepMinutes = nil
        }
        // A khatma target of zero would divide by zero and a negative one is
        // nonsense; both mean "not chosen", which resolves to the active
        // reciter's mushaf duration at read time. A positive value the user
        // chose is left exactly as written.
        if let target = out.khatmaTargetSeconds, target <= 0 {
            out.khatmaTargetSeconds = nil
        }
        // A deadline that has already passed belongs to a session that is
        // over; carrying it into the next launch would fire immediately.
        if let deadline = out.sleepDeadline, deadline <= Date() {
            out.sleepDeadline = nil
            out.sleepMinutes = nil
        }
        return out
    }
}

/// One of the fixed Timed Listening spans (spec 3.4).
///
/// A named type rather than a tuple so Home's chip grid and Now Playing's menu
/// iterate one list. Both screens advertise the timer, and two copies of the
/// five spans would eventually disagree about what "5h" means.
public struct SleepDuration: Identifiable, Hashable, Sendable {
    public let label: String
    public let minutes: Int

    public var id: Int { minutes }

    public init(label: String, minutes: Int) {
        self.label = label
        self.minutes = minutes
    }
}

/// The rules the transport follows, kept here so the engine and the UI agree
/// without either importing the other.
public enum PlaybackRules {

    /// Spec 3.4: the fixed Timed Listening spans. "Until time" is deliberately
    /// absent — it picks a moment rather than a span, and only Home can offer
    /// a clock picker.
    public static let sleepDurations: [SleepDuration] = [
        SleepDuration(label: "30m", minutes: 30),
        SleepDuration(label: "1h", minutes: 60),
        SleepDuration(label: "3h", minutes: 180),
        SleepDuration(label: "5h", minutes: 300),
        SleepDuration(label: "8h", minutes: 480),
    ]

    /// Spec 3.4: the only playback rates.
    public static let rates: [Double] = [0.75, 1.0, 1.25, 1.5]
    public static let defaultRate: Double = 1.0

    /// Nearest allowed rate rather than "unknown → 1.0", so a value that is
    /// merely off by a rounding error does not silently drop the user to 1x.
    public static func sanitized(rate: Double) -> Double {
        guard !rates.contains(rate), rate.isFinite else { return defaultRate }
        return rates.min { abs($0 - rate) < abs($1 - rate) } ?? defaultRate
    }

    /// How a rate reads: whole numbers drop the decimal (`1x`), fractions keep
    /// it (`1.25x`). Here rather than on each screen so Settings' picker and
    /// Now Playing's menu cannot show two different spellings of the same five
    /// values.
    public static func rateLabel(_ rate: Double) -> String {
        rate == rate.rounded() ? "\(Int(rate))x" : "\(rate)x"
    }

    /// Next surah in mushaf order, wrapping 114 → 1 so repeat-off at the end
    /// of the mushaf starts a new pass instead of stopping dead.
    public static func nextChapter(after chapter: Int, chapterIDs: [Int]) -> Int {
        guard let index = chapterIDs.firstIndex(of: chapter) else {
            return chapterIDs.first ?? 1
        }
        let next = chapterIDs.index(after: index)
        return next < chapterIDs.endIndex ? chapterIDs[next] : chapterIDs[0]
    }

    public static func previousChapter(before chapter: Int, chapterIDs: [Int]) -> Int {
        guard let index = chapterIDs.firstIndex(of: chapter) else {
            return chapterIDs.first ?? 1
        }
        return index > chapterIDs.startIndex ? chapterIDs[chapterIDs.index(before: index)]
                                              : chapterIDs[chapterIDs.index(before: chapterIDs.endIndex)]
    }
}
