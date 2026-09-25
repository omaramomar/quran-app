import XCTest
@testable import QuranCore

final class TimingLookupTests: XCTestCase {

    // MARK: time -> ayah

    func testTimeInsideRangeReturnsThatAyah() {
        XCTAssertEqual(TimingLookup.ayah(atMs: 0, in: Fixtures.fatihah), 1)
        XCTAssertEqual(TimingLookup.ayah(atMs: 3000, in: Fixtures.fatihah), 1)
        XCTAssertEqual(TimingLookup.ayah(atMs: 7000, in: Fixtures.fatihah), 2)
        XCTAssertEqual(TimingLookup.ayah(atMs: 78409, in: Fixtures.fatihah), 7)
    }

    func testRangeBoundariesResolveToTheLaterAyah() {
        // 6300 ends ayah 1 and starts ayah 2. The audio has moved on, so the
        // highlight must move too rather than lagging on the previous ayah.
        XCTAssertEqual(TimingLookup.ayah(atMs: 6300, in: Fixtures.fatihah), 2)
        XCTAssertEqual(TimingLookup.ayah(atMs: 16440, in: Fixtures.fatihah), 3)
    }

    func testTimePastEndClampsToLastAyah() {
        XCTAssertEqual(TimingLookup.ayah(atMs: 999_999, in: Fixtures.fatihah), 7)
    }

    func testTimeBeforeStartClampsToFirstAyah() {
        XCTAssertEqual(TimingLookup.ayah(atMs: -500, in: Fixtures.fatihah), 1)
    }

    func testTimeInsideGapStaysOnTheLastStartedAyah() {
        // 1200 falls in the silence between ayah 1 [0,1000] and ayah 2
        // [1500,2500]. Nothing is being recited, so the highlight stays on the
        // ayah whose recitation last began instead of jumping ahead into
        // silence; ayah 2 takes over at 1500, when it actually starts.
        XCTAssertEqual(TimingLookup.ayah(atMs: 1200, in: Fixtures.gapped), 1)
        XCTAssertEqual(TimingLookup.ayah(atMs: 1500, in: Fixtures.gapped), 2)
    }

    func testEmptyMapReturnsZeroRatherThanCrashing() {
        XCTAssertEqual(TimingLookup.ayah(atMs: 500, in: []), 0)
    }

    func testMalformedRangeReturnsZero() {
        XCTAssertEqual(TimingLookup.ayah(atMs: 500, in: [[0]]), 0)
    }

    // MARK: ayah -> time

    func testReverseLookupReturnsAyahStart() {
        XCTAssertEqual(TimingLookup.startMs(ofAyah: 3, in: Fixtures.fatihah), 16440)
    }

    func testReverseLookupOutOfBoundsIsNil() {
        XCTAssertNil(TimingLookup.startMs(ofAyah: 0, in: Fixtures.fatihah))
        XCTAssertNil(TimingLookup.startMs(ofAyah: 8, in: Fixtures.fatihah))
    }

    // MARK: duration

    func testDurationIsAlwaysComputedFromRange() {
        // Upstream reports duration: -35850 for 2:234. We never read it.
        XCTAssertEqual(TimingLookup.durationMs(ofAyah: 7, in: Fixtures.fatihah), 25010)
        XCTAssertNil(TimingLookup.durationMs(ofAyah: 99, in: Fixtures.fatihah))
    }

    // MARK: word segments

    func testWordIndexFindsContainingSegment() {
        XCTAssertEqual(TimingLookup.wordIndex(atMs: 600, segments: Fixtures.restartingSegments), 17)
        XCTAssertEqual(TimingLookup.wordIndex(atMs: 0, segments: Fixtures.restartingSegments), 16)
        XCTAssertEqual(TimingLookup.wordIndex(atMs: 3500, segments: Fixtures.restartingSegments), 21)
    }

    func testWordIndexPrefersTheLaterSegmentOnOverlap() {
        // Word 20 of the first pass ends at 2000; word 18 of the second pass
        // starts at 2000. At exactly 2000 the newer word has begun.
        XCTAssertEqual(
            TimingLookup.wordIndex(atMs: 2000, segments: Fixtures.restartingSegments), 18)
        // Just before the boundary the first pass is still current.
        XCTAssertEqual(
            TimingLookup.wordIndex(atMs: 1999, segments: Fixtures.restartingSegments), 20)
    }

    func testWordIndexOutsideAnySegmentIsNil() {
        XCTAssertNil(TimingLookup.wordIndex(atMs: 99_999, segments: Fixtures.restartingSegments))
        XCTAssertNil(TimingLookup.wordIndex(atMs: 10, segments: []))
    }

    func testWordIndexResolvesDuplicatedNumbersByContainment() {
        // 19 appears twice (1200–1600 in the first pass, 2400–2800 in the
        // second), as it does mid-ayah in 2:235. Matching by containment
        // means both occurrences resolve; a lookup that keyed on the word
        // number instead would find only the first and leave the restarted
        // run of the ayah unhighlighted.
        XCTAssertEqual(
            TimingLookup.wordIndex(atMs: 1400, segments: Fixtures.restartingSegments), 19)
        XCTAssertEqual(
            TimingLookup.wordIndex(atMs: 2600, segments: Fixtures.restartingSegments), 19)
        // Interior of the second pass, away from any boundary.
        XCTAssertEqual(
            TimingLookup.wordIndex(atMs: 2200, segments: Fixtures.restartingSegments), 18)
    }

    func testWordIndexIgnoresMalformedSegments() {
        let malformed: [[Double]] = [[1, 0], [2, 100, 200]]
        XCTAssertEqual(TimingLookup.wordIndex(atMs: 150, segments: malformed), 2)
    }

    // MARK: exhaustive agreement with a linear scan

    func testLookupMatchesLinearScanAcrossALargeMap() {
        let ranges = Fixtures.ranges(286)
        for ms in stride(from: -50, through: 300_000, by: 137) {
            let expected: Int
            if ms < ranges[0][0] {
                expected = 1
            } else if let last = ranges.lastIndex(where: { $0[0] <= ms }) {
                expected = last + 1
            } else {
                expected = 1
            }
            XCTAssertEqual(TimingLookup.ayah(atMs: ms, in: ranges), expected,
                           "mismatch at ms \(ms)")
        }
    }

    func testEveryStartAndEndOfA286AyahMapResolvesCorrectly() {
        let ranges = Fixtures.ranges(286)
        for (index, range) in ranges.enumerated() {
            XCTAssertEqual(TimingLookup.ayah(atMs: range[0], in: ranges), index + 1)
            XCTAssertEqual(TimingLookup.ayah(atMs: range[1], in: ranges), index + 1)
        }
    }
}
