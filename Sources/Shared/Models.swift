import Foundation

/// One surah, decoded from the bundled `chapters.json`.
public struct Surah: Codable, Hashable, Sendable {
    public let id: Int
    public let nameSimple: String
    public let nameArabic: String
    public let translatedName: String
    public let versesCount: Int
    public let revelationPlace: String
    public let pages: [Int]

    enum CodingKeys: String, CodingKey {
        case id, pages
        case nameSimple = "name_simple"
        case nameArabic = "name_arabic"
        case translatedName = "translated_name"
        case versesCount = "verses_count"
        case revelationPlace = "revelation_place"
    }
}

/// A recitation source: one reciter in one style (Murattal, Mujawwad, ...).
public struct Reciter: Codable, Hashable, Sendable {
    public let id: Int
    public let name: String
    /// The reciter's name in Arabic, when the metadata carries it.
    public let arabicName: String?
    public let style: String?

    public init(id: Int, name: String, style: String?, arabicName: String? = nil) {
        self.id = id
        self.name = name
        self.style = style
        self.arabicName = arabicName
    }

    /// "Minshawi" — the reciter's name on its own.
    ///
    /// The style suffix is deliberately not appended. Every reciter in the
    /// bundle is Murattal, so "Mahmoud Ali al Bana Murattal" says the same
    /// word eight times over while wrapping onto a second line in the hero.
    /// `style` stays on the record because it is the fact that keeps the
    /// list honest (murattal only — no mujawwad, no muallim); it just is
    /// not part of the label.
    public var displayName: String { name }

    private enum CodingKeys: String, CodingKey {
        case id, name, style
        case arabicName = "arabic_name"
    }
}

/// One reciter's timing map for one surah.
///
/// `ranges` is `[startMs, endMs]` per ayah where index 0 is ayah 1,
/// strictly ascending, and always exactly `surah.versesCount` long.
public struct SurahTimings: Codable, Hashable, Sendable {
    public let ranges: [[Int]]
    public let audioURL: String
    /// Container and encoded bitrate, when the source publishes them.
    public let format: String?
    public let bitrateKbps: Int?

    public init(
        ranges: [[Int]],
        audioURL: String,
        format: String? = nil,
        bitrateKbps: Int? = nil
    ) {
        self.ranges = ranges
        self.audioURL = audioURL
        self.format = format
        self.bitrateKbps = bitrateKbps
    }

    public var ayahCount: Int { ranges.count }

    /// Total length of the surah in milliseconds, computed end - start of the
    /// whole map. Never reads the upstream `duration` field: it is negative on
    /// many ayahs (spec 2.1).
    public var durationMs: Int {
        guard let first = ranges.first, let last = ranges.last else { return 0 }
        return max(0, last[1] - first[0])
    }
}

/// Word-level timings for the **one** reciter whose segments ship in the bundle.
///
/// Spec §2.2: every reciter would be ~30 MB, over the whole payload budget on
/// its own, so only the default reciter is bundled and the rest fall back to
/// ayah-level highlight. `reciter` is stored in the file rather than assumed,
/// so the loader can refuse a mismatch instead of showing another reciter's
/// word boundaries against a different recitation.
public struct WordSegments: Codable, Hashable, Sendable {
    /// The reciter these boundaries belong to.
    public let reciter: Int
    /// Chapter id → per-ayah `[[word, fromMs, toMs]]`, **0-based**: index 0 is ayah 1.
    public let chapters: [Int: [[[Double]]]]

    public init(reciter: Int, chapters: [Int: [[[Double]]]]) {
        self.reciter = reciter
        self.chapters = chapters
    }
}

/// A continuous stretch of verses to play, from `startChapter:startAyah`
/// through `endChapter:endAyah` inclusive (all 1-based), in mushaf order.
public struct PlaybackRange: Equatable, Sendable {
    public let startChapter: Int
    public let startAyah: Int
    public let endChapter: Int
    public let endAyah: Int

    public init(startChapter: Int, startAyah: Int, endChapter: Int, endAyah: Int) {
        self.startChapter = startChapter
        self.startAyah = startAyah
        self.endChapter = endChapter
        self.endAyah = endAyah
    }

    public var isValid: Bool {
        guard startChapter >= 1, endChapter >= 1, startAyah >= 1, endAyah >= 1 else { return false }
        return startChapter < endChapter
            || (startChapter == endChapter && startAyah <= endAyah)
    }
}
