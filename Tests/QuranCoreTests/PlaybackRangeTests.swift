import XCTest
@testable import QuranCore

final class PlaybackRangeTests: XCTestCase {
    func testSingleSurahRangeAcceptsAscendingAyahs() {
        let range = PlaybackRange(startChapter: 7, startAyah: 160, endChapter: 7, endAyah: 206)
        XCTAssertTrue(range.isValid)
    }

    func testRangeSpansMultipleSurahs() {
        let range = PlaybackRange(startChapter: 7, startAyah: 160, endChapter: 114, endAyah: 6)
        XCTAssertTrue(range.isValid)
    }

    func testEndBeforeStartIsInvalid() {
        XCTAssertFalse(
            PlaybackRange(startChapter: 7, startAyah: 160, endChapter: 7, endAyah: 159).isValid
        )
        XCTAssertFalse(
            PlaybackRange(startChapter: 8, startAyah: 1, endChapter: 7, endAyah: 1).isValid
        )
    }

    func testNonPositiveBoundsAreInvalid() {
        XCTAssertFalse(
            PlaybackRange(startChapter: 0, startAyah: 1, endChapter: 1, endAyah: 1).isValid
        )
        XCTAssertFalse(
            PlaybackRange(startChapter: 1, startAyah: 0, endChapter: 1, endAyah: 1).isValid
        )
    }
}
