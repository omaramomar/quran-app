import XCTest
@testable import QuranCore

/// Ali Jaber must resolve to real full-surah recordings, never to another
/// reciter and never to a per-ayah collection. The URLs are checked against
/// the source layout, not by reaching the network during tests.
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

    func testRecordingsAreFullSurahMP3FromTheVerifiedCDN() throws {
        let all = try timings()
        for chapter in ["1", "2", "114"] {
            let entry = try XCTUnwrap(all[chapter], "surah \(chapter) missing")
            XCTAssertEqual(
                entry.audio_url,
                String(
                    format: "https://cdn.mp3quran.net/audio/ali-jaber/r1/%03d.mp3",
                    Int(chapter) ?? 0
                )
            )
            XCTAssertEqual(entry.format, "mp3")
            XCTAssertNotNil(entry.bitrate_kbps)
            XCTAssertGreaterThan(entry.bitrate_kbps ?? 0, 0)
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
