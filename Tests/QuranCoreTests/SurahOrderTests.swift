import XCTest
@testable import QuranCore

/// The Quran's order is data, not a display preference. These guards make
/// sure no future change to sorting, decoding or navigation state can move a
/// surah away from its canonical number.
final class SurahOrderTests: XCTestCase {
    private static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/QuranCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
    }

    private func chapters() throws -> [Surah] {
        let directory = try XCTUnwrap(
            QuranBundleLoader.locate(in: Self.packageRoot),
            "QuranData not found under the package root"
        )
        return try QuranBundleLoader(directory: directory).chapters
    }

    func testThereAreExactlyOneHundredFourteenSurahs() throws {
        XCTAssertEqual(try chapters().count, 114)
    }

    func testIDsAreOneBasedContiguousAndUnique() throws {
        let ids = try chapters().map(\.id)
        XCTAssertEqual(ids, Array(1...114))
        XCTAssertEqual(Set(ids).count, 114)
    }

    func testFirstSurahIsAlFatihah() throws {
        let first = try XCTUnwrap(chapters().first)
        XCTAssertEqual(first.id, 1)
        XCTAssertEqual(first.nameSimple, "Al-Fatihah")
        XCTAssertEqual(first.nameArabic, "الفاتحة")
    }

    func testSecondSurahIsAlBaqarah() throws {
        let second = try XCTUnwrap(chapters().dropFirst().first)
        XCTAssertEqual(second.id, 2)
        XCTAssertEqual(second.nameSimple, "Al-Baqarah")
        XCTAssertEqual(second.nameArabic, "البقرة")
    }

    func testLastSurahIsAnNas() throws {
        let last = try XCTUnwrap(chapters().last)
        XCTAssertEqual(last.id, 114)
        XCTAssertEqual(last.nameSimple, "An-Nas")
    }

    func testCanonicalOpeningOrder() throws {
        let expected = [
            "Al-Fatihah", "Al-Baqarah", "Ali 'Imran", "An-Nisa",
            "Al-Ma'idah", "Al-An'am", "Al-A'raf", "Al-Anfal",
            "At-Tawbah", "Yunus",
        ]
        let actual = Array(try chapters().prefix(10).map(\.nameSimple))
        XCTAssertEqual(actual, expected)
    }

    func testEveryIDMapsToItsOwnName() throws {
        let byID = Dictionary(uniqueKeysWithValues: try chapters().map { ($0.id, $0.nameSimple) })
        XCTAssertEqual(byID.count, 114)
        XCTAssertEqual(byID[1], "Al-Fatihah")
        XCTAssertEqual(byID[2], "Al-Baqarah")
        XCTAssertEqual(byID[114], "An-Nas")
    }

    func testNavigationIndexRoundTripsInBothDirections() throws {
        let ids = try chapters().map(\.id)
        for chapter in ids {
            guard let index = ids.firstIndex(of: chapter) else {
                return XCTFail("surah \(chapter) missing from the index")
            }
            XCTAssertEqual(ids[index], chapter)
            if index + 1 < ids.count {
                XCTAssertEqual(ids[index + 1], chapter + 1)
            }
            if index > 0 {
                XCTAssertEqual(ids[index - 1], chapter - 1)
            }
        }
    }

    func testPageRangesAreCanonicalAndCoverOneToSixHundredFour() throws {
        let allPages = try chapters().flatMap { surah -> [Int] in
            guard let first = surah.pages.first, let last = surah.pages.last else { return [] }
            return Array(first...last)
        }
        let pages = Set(allPages).sorted()
        XCTAssertEqual(pages.first, 1)
        XCTAssertEqual(pages.last, 604)
        XCTAssertEqual(Set(pages).count, 604)
        XCTAssertEqual(pages, Array(1...604))
    }
}
