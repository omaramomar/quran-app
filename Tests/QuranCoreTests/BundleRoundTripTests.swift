import XCTest
@testable import QuranCore

/// Proves the Python pipeline and the Swift decoder agree on the *real*
/// generated dataset. Every earlier test runs against hand-written fixtures;
/// this is the one that catches a schema drift between the two sides.
final class BundleRoundTripTests: XCTestCase {

    private func data(_ relative: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/QuranCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
            .appendingPathComponent("Resources").appendingPathComponent("QuranData")
            .appendingPathComponent(relative)
        return try Data(contentsOf: root)
    }

    // MARK: text

    func testChaptersDecodeAndCountsAreAuthoritative() throws {
        let chapters = try QuranDataSource.chapters(from: data("chapters.json"))
        XCTAssertEqual(chapters.count, 114)
        XCTAssertEqual(chapters[0].id, 1)
        XCTAssertEqual(chapters[0].nameSimple, "Al-Fatihah")
        XCTAssertEqual(chapters[0].versesCount, 7)
        // Al-Qalam (68) and Al-Haqqah (69) are a well-known 52 / 52 pair;
        // picking a chapter far from the start catches off-by-one indexing.
        XCTAssertEqual(chapters[67].versesCount, 52)
        XCTAssertEqual(chapters[68].versesCount, 52)
        for chapter in chapters {
            XCTAssertFalse(chapter.nameSimple.isEmpty, "surah \(chapter.id) has no name")
            XCTAssertFalse(chapter.pages.isEmpty, "surah \(chapter.id) has no pages")
            XCTAssertGreaterThan(chapter.versesCount, 0, "surah \(chapter.id)")
        }
    }

    func testAyahTotalIsExactly6236() throws {
        let ayahs = try QuranDataSource.verses(from: data("ayahs.json"))
        XCTAssertEqual(ayahs.count, 114)
        let total = ayahs.values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(total, 6236, "the Quran has 6236 ayahs")
        // Spot-check a value far from the start, with Arabic script intact.
        // Verse arrays are 0-based: index 0 is ayah 1.
        XCTAssertEqual(ayahs[114]?.count, 6)
        XCTAssertTrue(ayahs[114]?[0].contains("قُلْ") ?? false,
                      "first ayah of An-Nas should start with قُلْ")
    }

    func testTranslationMatchesAyahCountsExactly() throws {
        let translation = try QuranDataSource.verses(from: data("translation.json"))
        let ayahs = try QuranDataSource.verses(from: data("ayahs.json"))
        XCTAssertEqual(translation.values.reduce(0) { $0 + $1.count }, 6236)
        for (surah, text) in translation {
            XCTAssertEqual(text.count, ayahs[surah]?.count ?? -1,
                           "translation length mismatch on surah \(surah)")
        }
    }

    // MARK: reciters and timings

    func testAtLeastOneReciterSurvivedValidation() throws {
        let reciters = try QuranDataSource.reciters(from: data("reciters.json"))
        XCTAssertFalse(reciters.isEmpty,
                       "every reciter was dropped — the dataset is unusable")
        XCTAssertEqual(Set(reciters.map(\.id)).count, reciters.count,
                       "duplicate reciter ids")
        for reciter in reciters {
            XCTAssertFalse(reciter.name.isEmpty)
        }
    }

    func testEveryTimingMapMatchesItsVerseCountAndValidates() throws {
        let chapters = try QuranDataSource.chapters(from: data("chapters.json"))
        let reciters = try QuranDataSource.reciters(from: data("reciters.json"))

        for reciter in reciters {
            let timings = try QuranDataSource.reciterTimings(
                from: data("timings/recitation-\(reciter.id).json"))
            XCTAssertEqual(timings.count, 114,
                           "reciter \(reciter.id) does not have all 114 surahs")

            for chapter in chapters {
                guard let map = timings[chapter.id] else {
                    XCTFail("reciter \(reciter.id) is missing surah \(chapter.id)")
                    continue
                }
                XCTAssertEqual(map.ranges.count, chapter.versesCount,
                               "reciter \(reciter.id) surah \(chapter.id)")
                XCTAssertNoThrow(
                    try Validation.validate(ranges: map.ranges,
                                            versesCount: chapter.versesCount),
                    "reciter \(reciter.id) surah \(chapter.id) failed validation"
                )
                XCTAssertGreaterThan(map.durationMs, 0,
                                     "reciter \(reciter.id) surah \(chapter.id)")
            }
        }
    }

    func testEveryAudioUrlIsAnAbsoluteHttpsUrl() throws {
        let reciters = try QuranDataSource.reciters(from: data("reciters.json"))
        var checked = 0
        for reciter in reciters {
            let timings = try QuranDataSource.reciterTimings(
                from: data("timings/recitation-\(reciter.id).json"))
            for (surah, map) in timings {
                XCTAssertTrue(map.audioURL.hasPrefix("https://"),
                              "reciter \(reciter.id) surah \(surah): \(map.audioURL)")
                checked += 1
            }
        }
        XCTAssertEqual(checked, reciters.count * 114)
    }

    func testAyahLookupWorksAgainstEveryRealTimingMap() throws {
        // The integration that matters: given a real map, does a mid-surah
        // timestamp resolve to the ayah whose range contains it?
        let chapters = try QuranDataSource.chapters(from: data("chapters.json"))
        let reciters = try QuranDataSource.reciters(from: data("reciters.json"))
        let target = chapters.first { $0.id == 36 }!   // Ya-Sin, 83 ayahs

        for reciter in reciters {
            let timings = try QuranDataSource.reciterTimings(
                from: data("timings/recitation-\(reciter.id).json"))
            guard let map = timings[36] else { continue }

            for ayah in stride(from: 1, through: target.versesCount, by: 7) {
                guard let start = TimingLookup.startMs(ofAyah: ayah, in: map.ranges)
                else { return XCTFail("no start for ayah \(ayah)") }
                XCTAssertEqual(TimingLookup.ayah(atMs: start, in: map.ranges), ayah,
                               "reciter \(reciter.id) ayah \(ayah)")
                XCTAssertEqual(TimingLookup.ayah(atMs: map.durationMs - 1, in: map.ranges),
                               target.versesCount,
                               "reciter \(reciter.id) end of surah")
            }
        }
    }

    func testPayloadStaysWithinBudget() throws {
        let reciters = try QuranDataSource.reciters(from: data("reciters.json"))
        var total = 0
        for name in ["chapters.json", "ayahs.json", "translation.json", "reciters.json"] {
            total += try data(name).count
        }
        for reciter in reciters {
            total += try data("timings/recitation-\(reciter.id).json").count
        }
        let mb = Double(total) / 1_000_000
        XCTAssertLessThan(mb, 25, "bundled payload is \(String(format: "%.2f", mb)) MB")
        XCTAssertGreaterThan(mb, 1, "payload looks too small — dataset incomplete")
    }
}
