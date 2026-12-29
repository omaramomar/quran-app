import XCTest
@testable import QuranCore

/// Maher Al-Muaiqly ships as 114 full-surah MP3s with per-ayah timings that
/// line up against the same recordings. The URLs and bitrate are checked
/// against the source layout, not by reaching the network during tests.
final class MaherAudioTests: XCTestCase {
    private static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func timings() throws -> [String: TimingsFileFixture] {
        let url = Self.packageRoot
            .appendingPathComponent("Resources/QuranData/timings/recitation-52.json")
        return try JSONDecoder().decode(
            [String: TimingsFileFixture].self,
            from: Data(contentsOf: url)
        )
    }

    func testAllOneHundredFourteenSurahsHaveRecordings() throws {
        XCTAssertEqual(try timings().count, 114)
    }

    func testRecordingsAreFullSurahMP3s() throws {
        let all = try timings()
        for chapter in 1...114 {
            let entry = try XCTUnwrap(all[String(chapter)], "surah \(chapter) missing")
            XCTAssertEqual(
                entry.audio_url,
                String(
                    format: "https://archive.org/download/quranpro-maher-al-muaiqly/%03d.mp3",
                    chapter
                )
            )
            XCTAssertEqual(entry.format, "mp3")
            XCTAssertEqual(entry.bitrate_kbps, 64)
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

    func testBasmalaIsNotShippedAsAnAyah() throws {
        let all = try timings()
        // Al-Fatihah opens with ayah 1 at 0; Al-Baqarah's ayah 1 starts after
        // the basmala, and At-Tawbah has no basmala at all.
        XCTAssertEqual(all["1"]?.ranges.first?.first, 0)
        XCTAssertGreaterThan(all["2"]?.ranges.first?.first ?? 0, 0)
        XCTAssertEqual(all["9"]?.ranges.first?.first, 0)
    }

    func testLoaderResolvesMaherTimingsAndAudio() throws {
        let directory = try XCTUnwrap(
            QuranBundleLoader.locate(in: Self.packageRoot),
            "QuranData not found under the package root"
        )
        let loader = try QuranBundleLoader(directory: directory)
        let reciter = try XCTUnwrap(loader.reciter(52))
        XCTAssertEqual(reciter.name, "Maher Al-Muaiqly")
        XCTAssertNotNil(loader.timings(reciter: 52, chapter: 1))
        XCTAssertEqual(
            loader.audioURL(reciter: 52, chapter: 1)?.absoluteString,
            "https://archive.org/download/quranpro-maher-al-muaiqly/001.mp3"
        )
        XCTAssertTrue(
            loader.durationsMsByChapter(reciter: 52).values.allSatisfy { $0 > 0 }
        )
    }
}

private struct TimingsFileFixture: Decodable {
    let audio_url: String
    let ranges: [[Int]]
    let format: String?
    let bitrate_kbps: Int?
}
