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

    // MARK: reciter attribution (spec 3.6 tuple includes reciter)

    func testEntryCarriesItsReciter() throws {
        let log = [History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 100, reciter: 4)]
        XCTAssertEqual(log[0].reciter, 4)
        XCTAssertEqual(History.decode(try History.encode(log)), log)
    }

    func testEntriesWithoutAReciterFieldStillDecodeAsUnknown() {
        // A log line written before the field existed must be skipped or read
        // as "unknown", never fatal — the log is append-only and outlives
        // schema changes.
        let legacy = #"{"day":"2026-09-25T12:00:00Z","chapter":36,"seconds":100}"#
        XCTAssertEqual(History.decode(legacy).count, 0)
    }

    // MARK: recently listened (Home grid)

    func testRecentIsMostRecentlyHeardFirstAndAggregatesSeconds() {
        let log = [
            History.Entry(day: day(2026, 9, 20), chapter: 36, seconds: 600, reciter: 2),
            History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 120, reciter: 4),
            History.Entry(day: day(2026, 9, 24), chapter: 36, seconds: 180, reciter: 4),
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 60, reciter: 4),
        ]
        let recent = History.recent(log, limit: 2)

        XCTAssertEqual(recent.map(\.chapter), [36, 1])
        // Total across both of 36's sittings, and the reciter of its latest one.
        XCTAssertEqual(recent[0].seconds, 840)
        XCTAssertEqual(recent[0].reciter, 4)
        XCTAssertEqual(recent[1].seconds, 120)
        XCTAssertEqual(recent[1].last, day(2026, 9, 25))
    }

    func testRecentRespectsLimitAndSurvivesAnEmptyLog() {
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 10),
            History.Entry(day: day(2026, 9, 25), chapter: 2, seconds: 10),
            History.Entry(day: day(2026, 9, 25), chapter: 3, seconds: 10),
        ]
        XCTAssertEqual(History.recent(log, limit: 2).map(\.chapter), [3, 2])
        XCTAssertEqual(History.recent([], limit: 4), [])
        XCTAssertEqual(History.recent(log, limit: 0), [])
    }

    func testRecentOrdersByLatestSittingNotByTotalSeconds() {
        // Chapter 2 has heard more overall, but chapter 7 was heard most
        // recently, so 7 must come first — this is a "recently" list, not a
        // "most listened" list (that ranking is Activity, stage 4).
        let log = [
            History.Entry(day: day(2026, 9, 10), chapter: 2, seconds: 5000),
            History.Entry(day: day(2026, 9, 25), chapter: 7, seconds: 10),
        ]
        XCTAssertEqual(History.recent(log, limit: 2).map(\.chapter), [7, 2])
    }

    // MARK: Activity ranking (spec 4: Most Listened chart + ranked surahs)

    func testSecondsByReciterAggregatesAndSkipsTheUnknownSentinel() {
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 100, reciter: 2),
            History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 50, reciter: 2),
            History.Entry(day: day(2026, 9, 25), chapter: 2, seconds: 40, reciter: 4),
            // reciter 0 is "unknown / predates the field": charting it would
            // draw a bar for a reciter nobody can name, so it is dropped.
            History.Entry(day: day(2026, 9, 25), chapter: 3, seconds: 999),
        ]
        XCTAssertEqual(History.secondsByReciter(in: log), [2: 150, 4: 40])
        XCTAssertEqual(History.secondsByReciter(in: []), [:])
    }

    func testTopChaptersRanksBySecondsThenChapterId() {
        let log = [
            History.Entry(day: day(2026, 9, 20), chapter: 2, seconds: 100),
            History.Entry(day: day(2026, 9, 21), chapter: 1, seconds: 100),
            History.Entry(day: day(2026, 9, 22), chapter: 36, seconds: 500),
            History.Entry(day: day(2026, 9, 23), chapter: 55, seconds: 10),
        ]
        let top = History.topChapters(limit: 3, in: log)
        // 36 leads; the 100-second tie between 1 and 2 resolves to mushaf
        // order regardless of dictionary iteration order.
        XCTAssertEqual(top.map(\.chapter), [36, 1, 2])
        XCTAssertEqual(top.map(\.seconds), [500, 100, 100])
    }

    func testTopChaptersOmitsZeroSecondsAndTreatsNonPositiveLimitAsEmpty() {
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 0),
            History.Entry(day: day(2026, 9, 25), chapter: 2, seconds: 30),
        ]
        XCTAssertEqual(History.topChapters(limit: 5, in: log).map(\.chapter), [2])
        XCTAssertTrue(History.topChapters(limit: 0, in: log).isEmpty)
        XCTAssertTrue(History.topChapters(limit: -1, in: log).isEmpty)
        XCTAssertTrue(History.topChapters(limit: 3, in: []).isEmpty)
    }

    func testTopChaptersCountsUnknownReciterEntries() {
        // Unlike the reciter chart, chapter totals include reciter == 0 —
        // a chapter total is a chapter total regardless of who recited, and
        // it must agree with secondsByChapter.
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 100),
            History.Entry(day: day(2026, 9, 25), chapter: 2, seconds: 60, reciter: 4),
        ]
        let top = History.topChapters(limit: 2, in: log)
        XCTAssertEqual(top.map(\.chapter), [36, 2])
        XCTAssertEqual(top[0].seconds, History.seconds(for: 36, in: log))
        XCTAssertEqual(top[0].seconds, History.secondsByChapter(in: log)[36])
    }

    func testTopRecitersRanksBySecondsThenReciterId() {
        let log = [
            History.Entry(day: day(2026, 9, 20), chapter: 2, seconds: 100, reciter: 7),
            History.Entry(day: day(2026, 9, 21), chapter: 1, seconds: 100, reciter: 3),
            History.Entry(day: day(2026, 9, 22), chapter: 36, seconds: 500, reciter: 9),
            // More seconds than anyone, but reciter 0 must still never rank —
            // it would surface a phantom bar at the top of the chart.
            History.Entry(day: day(2026, 9, 23), chapter: 4, seconds: 700),
        ]
        let top = History.topReciters(limit: 3, in: log)
        XCTAssertEqual(top.map(\.reciter), [9, 3, 7])
        XCTAssertEqual(top.map(\.seconds), [500, 100, 100])
        XCTAssertTrue(top.allSatisfy { $0.reciter != 0 })
        XCTAssertTrue(History.topReciters(limit: 0, in: log).isEmpty)
        XCTAssertTrue(History.topReciters(limit: -1, in: log).isEmpty)
    }
}
