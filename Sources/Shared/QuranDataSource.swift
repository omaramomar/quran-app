import Foundation

/// Typed decoding of the bundled `QuranData/` JSON into models.
///
/// Nothing here reaches the network. Every function takes `Data` so the exact
/// same code path runs against the app bundle, a fixture, and the round-trip
/// test over the real generated dataset.
public enum QuranDataSource {

    private struct TimingsFile: Decodable {
        let audio_url: String
        let ranges: [[Int]]
        let format: String?
        let bitrate_kbps: Int?
    }

    private typealias StringKeyed = [String: [String]]

    public static func chapters(from data: Data) throws -> [Surah] {
        try JSONDecoder().decode([Surah].self, from: data)
    }

    public static func reciters(from data: Data) throws -> [Reciter] {
        try JSONDecoder().decode([Reciter].self, from: data)
    }

    public static func podcasts(from data: Data) throws -> [PodcastEpisode] {
        try PodcastCatalog.decode(data)
    }

    public static func timings(from data: Data) throws -> SurahTimings {
        let file = try JSONDecoder().decode(TimingsFile.self, from: data)
        return SurahTimings(
            ranges: file.ranges,
            audioURL: file.audio_url,
            format: file.format,
            bitrateKbps: file.bitrate_kbps
        )
    }

    /// Decode *and* validate against the declared verse count. A timing map of
    /// the wrong length is a build-time bug or a corrupted bundle; surfacing it
    /// as an error is the difference between "this surah won't play" and "every
    /// ayah highlight is silently off by one."
    public static func timings(from data: Data, versesCount: Int) throws -> SurahTimings {
        let timings = try timings(from: data)
        try Validation.validate(ranges: timings.ranges, versesCount: versesCount)
        return timings
    }

    /// `{surahId: [text per ayah, 1-based]}` for Uthmani text or translation.
    public static func verses(from data: Data) throws -> [Int: [String]] {
        try JSONDecoder().decode([Int: [String]].self, from: data)
    }

    /// Word segments for the single bundled reciter.
    ///
    /// Throwing here — unlike `verses(from:)` — is deliberate: a corrupt
    /// `segments.json` must fail loudly in a test rather than silently decode
    /// into a reading view that never highlights a word. The loader above
    /// converts this failure into "no word highlight"; nothing else does.
    public static func segments(from data: Data) throws -> WordSegments {
        try JSONDecoder().decode(WordSegments.self, from: data)
    }

    /// `{surahId: {audio_url, ranges}}` for a whole reciter.
    public static func reciterTimings(from data: Data) throws -> [Int: SurahTimings] {
        let raw = try JSONDecoder().decode([Int: TimingsFile].self, from: data)
        var out: [Int: SurahTimings] = [:]
        out.reserveCapacity(raw.count)
        for (surah, file) in raw {
            out[surah] = SurahTimings(ranges: file.ranges, audioURL: file.audio_url)
        }
        return out
    }
}
