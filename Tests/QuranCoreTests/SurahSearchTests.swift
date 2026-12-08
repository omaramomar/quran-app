import XCTest
@testable import QuranCore

final class SurahSearchTests: XCTestCase {
    private var chapters: [Surah] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let directory = QuranBundleLoader.locate(in: root)!
        return try! QuranBundleLoader(directory: directory).chapters
    }

    func testEmptyQueryShowsEverySurah() {
        XCTAssertEqual(chapters.filter { SurahSearch.matches($0, query: "") }.count, 114)
    }

    func testEnglishNameFindsTheRightSurah() {
        let found = chapters.filter { SurahSearch.matches($0, query: "Al-Fatihah") }
        XCTAssertEqual(found.map(\.id), [1])
    }

    func testEnglishNameIsCaseInsensitive() {
        let found = chapters.filter { SurahSearch.matches($0, query: "al-baqarah") }
        XCTAssertEqual(found.map(\.id), [2])
    }

    func testArabicNameFindsTheRightSurah() {
        let found = chapters.filter { SurahSearch.matches($0, query: "البقرة") }
        XCTAssertEqual(found.map(\.id), [2])
    }

    func testCanonicalNumberResolvesToItsSurah() {
        XCTAssertEqual(chapters.filter { SurahSearch.matches($0, query: "1") }.first?.id, 1)
        XCTAssertEqual(chapters.filter { SurahSearch.matches($0, query: "2") }.first?.id, 2)
        let last = chapters.filter { SurahSearch.matches($0, query: "114") }
        XCTAssertEqual(last.map(\.id), [114])
    }

    func testNumberIsMushafOrderNotArrayIndex() {
        for surah in chapters {
            XCTAssertTrue(SurahSearch.matches(surah, query: String(surah.id)))
        }
    }
}
