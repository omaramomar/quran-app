import XCTest
@testable import QuranCore

final class ValidationTests: XCTestCase {

    func testValidTimingPasses() throws {
        try Validation.validate(ranges: Fixtures.fatihah, versesCount: 7)
    }

    func testCountMismatchIsRejectedWithBothNumbers() {
        XCTAssertThrowsError(try Validation.validate(ranges: Fixtures.fatihah, versesCount: 8)) {
            guard case Validation.Error.countMismatch(let got, let want) = $0 else {
                return XCTFail("wrong error: \($0)")
            }
            XCTAssertEqual(got, 7)
            XCTAssertEqual(want, 8)
        }
    }

    func testEmptyRecitationIsRejected() {
        XCTAssertThrowsError(try Validation.validate(fileSize: 0)) {
            XCTAssertEqual($0 as? Validation.Error, .emptyAudio)
        }
        XCTAssertNoThrow(try Validation.validate(fileSize: 1))
    }

    func testZeroLengthRangeIsRejected() {
        XCTAssertThrowsError(try Validation.validate(ranges: [[100, 100]], versesCount: 1)) {
            XCTAssertEqual($0 as? Validation.Error, .nonPositiveRange(at: 0))
        }
    }

    func testReversedRangeIsRejected() {
        XCTAssertThrowsError(try Validation.validate(ranges: [[200, 100]], versesCount: 1)) {
            XCTAssertEqual($0 as? Validation.Error, .nonPositiveRange(at: 0))
        }
    }

    func testNonAscendingOrderIsRejected() {
        // Only the *starts* must ascend: 500 starts before the previous start.
        XCTAssertThrowsError(
            try Validation.validate(ranges: [[1000, 2000], [500, 3000]], versesCount: 2)
        ) {
            XCTAssertEqual($0 as? Validation.Error, .nonAscending(at: 1))
        }
    }

    func testOverlappingTimestampsAreAccepted() {
        // Upstream timestamps routinely overlap by a few milliseconds:
        // recitation 10 overlaps every ayah of Al-Fatihah by ~9ms, and the
        // shipped bundle contains 6124 such overlaps. Rejecting them would
        // make real data fail to decode at runtime, so starts ascend but
        // ranges may still overlap.
        XCTAssertNoThrow(
            try Validation.validate(ranges: [[0, 2760], [2751, 6281]], versesCount: 2)
        )
    }

    func testMalformedRangeIsRejected() {
        XCTAssertThrowsError(try Validation.validate(ranges: [[0]], versesCount: 1)) {
            XCTAssertEqual($0 as? Validation.Error, .malformedRange(at: 0))
        }
    }

    func testUpstreamNegativeDurationIsNeverConsulted() {
        // Documented landmine (spec 2.1): upstream reports duration: -35850
        // for 2:234. Our own computation stays positive regardless.
        XCTAssertEqual(TimingLookup.durationMs(ofAyah: 1, in: [[0, 6300]]), 6300)
        XCTAssertNoThrow(try Validation.validate(ranges: [[0, 6300]], versesCount: 1))
    }

    func testErrorDescriptionsAreReadable() {
        XCTAssertTrue("\(Validation.Error.emptyAudio)".contains("file_size=0"))
        XCTAssertTrue("\(Validation.Error.countMismatch(got: 1, want: 2))"
            .contains("verses_count 2"))
    }
}
