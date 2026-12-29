import XCTest
@testable import QuranCore

/// Ali Jaber must resolve to real full-surah recordings, never to another
/// reciter and never to a per-ayah collection. The URLs point at the 320 kbps
/// archive.org item whose durations match the timing source, and are checked
/// against the source layout rather than by reaching the network during tests.
final class AliJaberAudioTests: XCTestCase {
    private static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func timings() throws -> [String: TimingsFileFixture] {
        let root = Self.packageRoot
            .appendingPathComponent("Resources/QuranData/timings")
        let url = root.appendingPathComponent("recitation-24.json")
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([String: TimingsFileFixture].self, from: data)
    }

    func testAllOneHundredFourteenSurahsHaveRecordings() throws {
        XCTAssertEqual(try timings().count, 114)
    }

    func testRecordingsAreFullSurahMP3FromTheHighQualityArchive() throws {
        let all = try timings()
        let expected = [
            "1": "https://archive.org/download/002SAlBaqarah/001S_AlFatihah.mp3",
            "2": "https://archive.org/download/002SAlBaqarah/002S_AlBaqarah.mp3",
            "3": "https://archive.org/download/002SAlBaqarah/003S_Al%27Imran.mp3",
            "114": "https://archive.org/download/002SAlBaqarah/114S_AnNas.mp3",
        ]
        for (chapter, url) in expected {
            let entry = try XCTUnwrap(all[chapter], "surah \(chapter) missing")
            XCTAssertEqual(entry.audio_url, url)
            XCTAssertEqual(entry.format, "mp3")
            XCTAssertEqual(entry.bitrate_kbps, 320)
        }
        for entry in all.values {
            XCTAssertTrue(
                entry.audio_url.hasPrefix("https://archive.org/download/002SAlBaqarah/")
            )
            XCTAssertEqual(entry.bitrate_kbps, 320)
        }
    }

    func testNoPerAyahURLsLeakedIntoTheFullSurahMap() throws {
        for entry in try timings().values {
            XCTAssertFalse(entry.audio_url.contains("everyayah"))
            XCTAssertTrue(entry.audio_url.hasSuffix(".mp3"))
        }
    }

    func testAyahRangesMatchEachSurahVerseCount() throws {
        let chapters = try JSONDecoder().decode(
            [Surah].self,
            from: Data(contentsOf: Self.packageRoot
                .appendingPathComponent("Resources/QuranData/chapters.json"))
        )
        let all = try timings()
        for surah in chapters {
            let entry = try XCTUnwrap(all[String(surah.id)])
            XCTAssertEqual(entry.ranges.count, surah.versesCount, "surah \(surah.id)")
        }
    }
}

private struct TimingsFileFixture: Decodable {
    let audio_url: String
    let ranges: [[Int]]
    let format: String?
    let bitrate_kbps: Int?
}
