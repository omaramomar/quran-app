import XCTest
@testable import QuranCore

final class HistoryTests: XCTestCase {

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    // MARK: streak

    func testStreakCountsConsecutiveDays() {
        let log = [
            History.Entry(day: day(2026, 9, 23), chapter: 36, seconds: 600),
            History.Entry(day: day(2026, 9, 24), chapter: 36, seconds: 600),
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 600),
        ]
        XCTAssertEqual(History.streak(log: log, today: day(2026, 9, 25)), 3)
    }

    func testStreakBreaksOnGap() {
        let log = [
            History.Entry(day: day(2026, 9, 22), chapter: 36, seconds: 600),
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 600),
        ]
        XCTAssertEqual(History.streak(log: log, today: day(2026, 9, 25)), 1)
    }

    func testStreakIsZeroWhenTodayIsNotListenedYet() {
        let log = [History.Entry(day: day(2026, 9, 24), chapter: 36, seconds: 600)]
        XCTAssertEqual(History.streak(log: log, today: day(2026, 9, 25)), 0)
    }

    func testStreakIgnoresSubThresholdDays() {
        let log = [History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 10)]
        XCTAssertEqual(History.streak(log: log, today: day(2026, 9, 25)), 0)
    }

    func testStreakAggregatesEntriesFromTheSameDay() {
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 40),
            History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 40),
        ]
        // 80s total clears the 60s threshold even though neither entry does alone.
        XCTAssertEqual(History.streak(log: log, today: day(2026, 9, 25)), 1)
    }

    func testEmptyLogHasNoStreak() {
        XCTAssertEqual(History.streak(log: [], today: day(2026, 9, 25)), 0)
    }

    // MARK: listed / not yet

    func testListedThresholdIsSixtyPercent() {
        let durations = [36: 1000]
        XCTAssertTrue(History.isListed(chapter: 36, seconds: 600, durations: durations))
        XCTAssertFalse(History.isListed(chapter: 36, seconds: 599, durations: durations))
    }

    func testUnknownDurationIsNotListedRatherThanCrashing() {
        XCTAssertFalse(History.isListed(chapter: 1, seconds: 999_999, durations: [36: 1000]))
        XCTAssertFalse(History.isListed(chapter: 36, seconds: 600, durations: [:]))
        XCTAssertFalse(History.isListed(chapter: 36, seconds: 600, durations: [36: 0]))
    }

    // MARK: khatma

    func testKhatmaPercent() {
        XCTAssertEqual(History.khatmaPercent(seconds: 500, target: 2000), 25)
        XCTAssertEqual(History.khatmaPercent(seconds: 0, target: 2000), 0)
    }

    func testKhatmaClampsBothEndsAndHandlesZeroTarget() {
        XCTAssertEqual(History.khatmaPercent(seconds: 9999, target: 2000), 100)
        XCTAssertEqual(History.khatmaPercent(seconds: -10, target: 2000), 0)
        XCTAssertEqual(History.khatmaPercent(seconds: 500, target: 0), 0)
    }

    // MARK: totals

    func testTotalSecondsSumsAcrossChapters() {
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 100),
            History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 50),
        ]
        XCTAssertEqual(History.totalSeconds(in: log), 150)
        XCTAssertEqual(History.seconds(for: 36, in: log), 100)
        XCTAssertEqual(History.seconds(for: 2, in: log), 0)
        XCTAssertEqual(History.secondsByChapter(in: log), [36: 100, 1: 50])
    }

    // MARK: persistence

    func testRoundTripThroughJSONL() throws {
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 100),
            History.Entry(day: day(2026, 9, 26), chapter: 1, seconds: 5),
        ]
        let text = try History.encode(log)
        XCTAssertTrue(text.hasSuffix("\n"))
        XCTAssertEqual(History.decode(text), log)
    }

    func testEncodingEmptyLogIsEmpty() throws {
        XCTAssertEqual(try History.encode([]), "")
        XCTAssertEqual(History.decode(""), [])
    }

    func testMalformedJSONLLineIsSkippedNotFatal() throws {
        let good = try History.encode(
            [History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 1)]
        )
        let text = "{not json\n" + good + "\ntrailing garbage\n"
        XCTAssertEqual(History.decode(text).count, 1)
    }
}
