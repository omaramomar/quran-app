import XCTest
@testable import QuranCore

final class TimeFormatTests: XCTestCase {
    func testZero() {
        XCTAssertEqual(TimeFormat.clock(seconds: 0), "0:00")
    }

    func testSingleDigitSecondsArePadded() {
        XCTAssertEqual(TimeFormat.clock(seconds: 468), "7:48")
        XCTAssertEqual(TimeFormat.clock(seconds: 5), "0:05")
    }

    func testHoursAppearOnlyWhenPresent() {
        XCTAssertEqual(TimeFormat.clock(seconds: 5592), "1:33:12")
        XCTAssertEqual(TimeFormat.clock(seconds: 3599), "59:59")
        XCTAssertEqual(TimeFormat.clock(seconds: 3600), "1:00:00")
    }

    func testNegativeInputClampsToZero() {
        XCTAssertEqual(TimeFormat.clock(seconds: -5), "0:00")
    }

    func testSixtySecondsCarries() {
        XCTAssertEqual(TimeFormat.clock(seconds: 59), "0:59")
        XCTAssertEqual(TimeFormat.clock(seconds: 60), "1:00")
        XCTAssertEqual(TimeFormat.clock(seconds: 119), "1:59")
    }

    func testMillisecondConvenienceTruncates() {
        // 7789ms is 7.789s: truncated to whole seconds, then rendered in the
        // same padded clock format as every other value.
        XCTAssertEqual(TimeFormat.clock(ms: 7789), "0:07")
        XCTAssertEqual(TimeFormat.clock(ms: 7789), TimeFormat.clock(seconds: 7))
        XCTAssertEqual(TimeFormat.clock(ms: 61_400), "1:01")
        // Truncation, not rounding: 1999ms is still the first second.
        XCTAssertEqual(TimeFormat.clock(ms: 1999), "0:01")
    }
}
