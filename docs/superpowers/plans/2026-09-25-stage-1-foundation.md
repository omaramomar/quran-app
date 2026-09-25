# Stage 1 — Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development (recommended) or executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Produce a validated, bundled Quran dataset and a platform-independent Swift core (timing sync, seek, download state machine, history/streak logic) that passes a real test suite running locally on Linux.

**Architecture:** A single Swift Package (`QuranCore`) holds all logic that does not need Apple frameworks, so it compiles and tests on a machine with no Xcode. A Python pipeline fetches and *validates* upstream data before emitting JSON into the app bundle — validation happens once at build time so the app never has to defend against upstream breakage at runtime.

**Tech Stack:** Swift 6.4.0 (local toolchain, `$HOME/.local/share/swift-6.4.0`), Python 3.14, `api.quran.com`.

**Spec:** `docs/superpowers/specs/2026-09-25-quran-audio-player-design.md` (read §2 and §12 first — they define the data landmines and the verification strategy).

---

## File structure

```
quran-player/
├── Package.swift                          # QuranCore library + test target; Linux-compatible
├── Sources/QuranCore/
│   ├── Models.swift                       # Surah, Reciter, AyahTiming, TimingMap — value types only
│   ├── TimingLookup.swift                 # ayah-from-time, time-from-ayah, word containment
│   ├── Validation.swift                   # payload rules; rejects the upstream landmines
│   ├── DownloadState.swift                # pure state machine, no URL involved
│   ├── History.swift                      # JSONL log, streak, khatma, listed/not-yet
│   ├── TimeFormat.swift                   # seconds -> "7:48"
│   └── QuranDataSource.swift              # decode bundled JSON into models
├── Tests/QuranCoreTests/
│   ├── TimingLookupTests.swift
│   ├── ValidationTests.swift
│   ├── DownloadStateTests.swift
│   ├── HistoryTests.swift
│   ├── TimeFormatTests.swift
│   └── Fixtures.swift                     # in-memory sample data shared by tests
├── Scripts/
│   ├── fetch_data.py                      # fetch + validate + emit bundled JSON
│   └── test_fetch_data.py                 # unit tests for the pipeline
├── QuranData/                             # emitted output, committed
│   ├── chapters.json
│   ├── ayahs.json
│   ├── translation.json
│   ├── reciters.json
│   └── timings/recitation-{id}.json
└── docs/superpowers/{specs,plans}/
```

**Boundary rule:** `Sources/QuranCore/` may import `Foundation` only. No `UIKit`, `AVFoundation`, `SwiftUI`, `WidgetKit`. This is what makes Linux verification possible, and it is enforced in Task 1 by a grep test.

---

## Task 1: Package skeleton + import guard

**Files:**
- Create: `Package.swift`
- Create: `Sources/QuranCore/Models.swift`
- Create: `Tests/QuranCoreTests/ImportGuardTests.swift`

- [ ] **Step 1: Write the failing test**

Create `Tests/QuranCoreTests/ImportGuardTests.swift`:

```swift
import XCTest
import Foundation

final class ImportGuardTests: XCTestCase {
    /// QuranCore must stay Linux-testable. If this fails, someone imported
    /// an Apple-only framework and local verification is now impossible.
    func testNoAppleOnlyFrameworksAreImported() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/QuranCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
            .appendingPathComponent("Sources")
        let banned = ["UIKit", "AVFoundation", "SwiftUI", "WidgetKit", "Combine"]
        var offenders: [String] = []
        let files = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for framework in banned
            where text.contains("import \(framework)") {
                offenders.append("\(file.lastPathComponent): \(framework)")
            }
        }
        XCTAssertTrue(offenders.isEmpty, "Apple-only imports found: \(offenders)")
    }
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `swift test --filter ImportGuardTests`
Expected: FAIL — `Sources/QuranCore/Models.swift` does not exist yet (compile error), or `No such module`.

- [ ] **Step 3: Write `Package.swift`**

```swift
// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "QuranCore",
    platforms: [.macOS(.v13)],
    products: [.library(name: "QuranCore", targets: ["QuranCore"])],
    targets: [
        .target(name: "QuranCore"),
        .testTarget(name: "QuranCoreTests", dependencies: ["QuranCore"]),
    ]
)
```

Note: `platforms` does not prevent Linux builds — it only sets the Apple floor.

- [ ] **Step 4: Write `Sources/QuranCore/Models.swift` skeleton**

Create with the types below and no logic yet:

```swift
import Foundation

public struct Surah: Codable, Hashable, Sendable {
    public let id: Int
    public let nameSimple: String
    public let nameArabic: String
    public let translatedName: String
    public let versesCount: Int
    public let revelationPlace: String
    public let pages: [Int]

    enum CodingKeys: String, CodingKey {
        case id, pages
        case nameSimple = "name_simple"
        case nameArabic = "name_arabic"
        case translatedName = "translated_name"
        case versesCount = "verses_count"
        case revelationPlace = "revelation_place"
    }
}

public struct Reciter: Codable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let style: String?
}

public struct AyahText: Codable, Hashable, Sendable {
    public let key: String   // "2:255"
    public let text: String
}

/// One reciter's timing map for one surah: index 0 == ayah 1.
public struct SurahTimings: Codable, Hashable, Sendable {
    /// [startMs, endMs] per ayah, length == surah.versesCount
    public let ranges: [[Int]]
    public let audioURL: String
}
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `swift test --filter ImportGuardTests`
Expected: `Executed 1 test, with 0 failures`

- [ ] **Step 6: Commit**

```bash
git add Package.swift Sources Tests
git commit -m "chore: add QuranCore package skeleton with import guard"
```

---

## Task 2: Timing lookup (the core sync primitive)

**Files:**
- Create: `Sources/QuranCore/TimingLookup.swift`
- Test: `Tests/QuranCoreTests/TimingLookupTests.swift`
- Test helper: `Tests/QuranCoreTests/Fixtures.swift`

This is the component the spec §3.3 calls "the part you said not to mess up." Test it before anything else uses it.

- [ ] **Step 1: Write `Fixtures.swift`**

```swift
import Foundation
@testable import QuranCore

enum Fixtures {
    /// Matches the real shape of Surah Al-Fatihah timings (7 ayahs, ms).
    static let fatihah: [[Int]] = [
        [0,     6300],
        [6300,  16440],
        [16440, 25120],
        [25120, 32440],
        [32440, 43990],
        [43990, 53400],
        [53400, 78410],
    ]

    /// A range that contains a gap, to prove gaps do not break lookup.
    static let gapped: [[Int]] = [
        [0, 1000],
        [1500, 2500],
    ]

    static func ranges(_ n: Int) -> [[Int]] {
        (0..<n).map { [$0 * 1000, $0 * 1000 + 900] }
    }
}
```

- [ ] **Step 2: Write the failing tests**

Create `Tests/QuranCoreTests/TimingLookupTests.swift`:

```swift
import XCTest
@testable import QuranCore

final class TimingLookupTests: XCTestCase {

    func testTimeInsideRangeReturnsThatAyah() {
        XCTAssertEqual(TimingLookup.ayah(atMs: 0, in: Fixtures.fatihah), 1)
        XCTAssertEqual(TimingLookup.ayah(atMs: 3000, in: Fixtures.fatihah), 1)
        XCTAssertEqual(TimingLookup.ayah(atMs: 7000, in: Fixtures.fatihah), 2)
        XCTAssertEqual(TimingLookup.ayah(atMs: 78409, in: Fixtures.fatihah), 7)
    }

    func testRangeBoundariesAreInclusive() {
        // 6300 is the end of ayah 1 and the start of ayah 2 -> later ayah wins
        XCTAssertEqual(TimingLookup.ayah(atMs: 6300, in: Fixtures.fatihah), 2)
    }

    func testTimePastEndClampsToLastAyah() {
        XCTAssertEqual(TimingLookup.ayah(atMs: 999_999, in: Fixtures.fatihah), 7)
    }

    func testTimeInGapResolvesToEnclosingAyah() {
        // 1200 falls between ayah 1 [0,1000] and ayah 2 [1500,2500]
        XCTAssertEqual(TimingLookup.ayah(atMs: 1200, in: Fixtures.gapped), 2)
    }

    func testEmptyRangesReturnsZero() {
        XCTAssertEqual(TimingLookup.ayah(atMs: 500, in: []), 0)
    }

    func testReverseLookupReturnsAyahStart() {
        let ms = TimingLookup.startMs(ofAyah: 3, in: Fixtures.fatihah)
        XCTAssertEqual(ms, 16440)
    }

    func testReverseLookupOutOfBoundsIsNil() {
        XCTAssertNil(TimingLookup.startMs(ofAyah: 0, in: Fixtures.fatihah))
        XCTAssertNil(TimingLookup.startMs(ofAyah: 8, in: Fixtures.fatihah))
    }

    func testAyahDurationIgnoresUpstreamDurationField() {
        // Upstream `duration` is known-wrong (negative). We always compute end-start.
        XCTAssertEqual(TimingLookup.durationMs(ofAyah: 7, in: Fixtures.fatihah), 25010)
    }

    func testLookupIsCorrectAtEveryBoundaryOfALargeMap() {
        let ranges = Fixtures.ranges(286)
        for (i, r) in ranges.enumerated() {
            let ayah = TimingLookup.ayah(atMs: r[0], in: ranges)
            XCTAssertEqual(ayah, i + 1, "start of ayah \(i + 1)")
            XCTAssertEqual(TimingLookup.ayah(atMs: r[1], in: ranges), i + 1)
        }
    }

    func testBinarySearchMatchesLinearScan() {
        let ranges = Fixtures.ranges(286)
        for ms in stride(from: 0, through: 286_000, by: 137) {
            let expected = ranges.lastIndex { $0[0] <= ms }.map { $0 + 1 } ?? 1
            XCTAssertEqual(TimingLookup.ayah(atMs: ms, in: ranges), expected, "ms \(ms)")
        }
    }
}
```

- [ ] **Step 3: Run to verify failure**

Run: `swift test --filter TimingLookupTests`
Expected: FAIL — `cannot find 'TimingLookup' in scope`

- [ ] **Step 4: Implement `Sources/QuranCore/TimingLookup.swift`**

```swift
import Foundation

/// Pure functions mapping audio time <-> ayah. No AVFoundation, no state.
/// `ranges` is [startMs, endMs] per ayah, index 0 == ayah 1, ascending.
public enum TimingLookup {

    /// Returns the 1-based ayah containing `ms`. Clamps out-of-range input.
    public static func ayah(atMs ms: Int, in ranges: [[Int]]) -> Int {
        guard let first = ranges.first, first.count == 2 else { return 0 }
        if ms < first[0] { return 1 }
        var lo = 0, hi = ranges.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if ranges[mid][0] <= ms { lo = mid } else { hi = mid - 1 }
        }
        return lo + 1
    }

    /// Start timestamp of a 1-based ayah, or nil when out of bounds.
    public static func startMs(ofAyah ayah: Int, in ranges: [[Int]]) -> Int? {
        guard ayah >= 1, ayah <= ranges.count else { return nil }
        return ranges[ayah - 1][0]
    }

    /// Always computed as end - start. Upstream `duration` is wrong (negative
    /// on many ayahs) and is never read.
    public static func durationMs(ofAyah ayah: Int, in ranges: [[Int]]) -> Int? {
        guard ayah >= 1, ayah <= ranges.count else { return nil }
        let r = ranges[ayah - 1]
        return max(0, r[1] - r[0])
    }

    /// Index of the word segment containing `ms`.
    ///
    /// Upstream segment word-numbers restart partway through an ayah (18,19,20
    /// appears twice in 2:235), so we never index by word number — we find the
    /// segment that *contains* the time and prefer the highest word number on
    /// ties.
    public static func wordIndex(atMs ms: Int, segments: [[Double]]) -> Int? {
        var best: (word: Int, start: Double)?
        for seg in segments where seg.count == 3 {
            let word = Int(seg[0]), start = seg[1], end = seg[2]
            if ms >= Int(start) && ms <= Int(end) {
                if best == nil || word >= best!.word {
                    best = (word, start)
                }
            }
        }
        return best?.word
    }
}
```

- [ ] **Step 5: Run to verify pass**

Run: `swift test --filter TimingLookupTests`
Expected: all tests PASS.

- [ ] **Step 6: Commit**

```bash
git add Sources/QuranCore/TimingLookup.swift Tests/QuranCoreTests/
git commit -m "feat: ayah timing lookup with boundary and gap coverage"
```

---

## Task 3: Time formatting

**Files:**
- Create: `Sources/QuranCore/TimeFormat.swift`
- Test: `Tests/QuranCoreTests/TimeFormatTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import QuranCore

final class TimeFormatTests: XCTestCase {
    func testZero() { XCTAssertEqual(TimeFormat.clock(seconds: 0), "0:00") }
    func testSingleDigitsPad() { XCTAssertEqual(TimeFormat.clock(seconds: 468), "7:48") }
    func testHoursAppear() {
        XCTAssertEqual(TimeFormat.clock(seconds: 5592), "1:33:12")
    }
    func testNegativeClampsToZero() {
        XCTAssertEqual(TimeFormat.clock(seconds: -5), "0:00")
    }
    func testSixtySecondsCarries() {
        XCTAssertEqual(TimeFormat.clock(seconds: 60), "1:00")
        XCTAssertEqual(TimeFormat.clock(seconds: 59), "0:59")
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter TimeFormatTests`
Expected: FAIL — `cannot find 'TimeFormat' in scope`

- [ ] **Step 3: Implement**

```swift
import Foundation

public enum TimeFormat {
    /// Seconds -> "7:48" or "1:33:12". Negative input renders as 0:00.
    public static func clock(seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0
            ? "\(h):\(String(format: "%02d", m)):\(String(format: "%02d", sec))"
            : "\(m):\(String(format: "%02d", sec))"
    }

    public static func clock(ms: Int) -> String {
        clock(seconds: ms / 1000)
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter TimeFormatTests` → PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/QuranCore/TimeFormat.swift Tests/QuranCoreTests/TimeFormatTests.swift
git commit -m "feat: clock formatting for scrubber timestamps"
```

---

## Task 4: Download state machine

**Files:**
- Create: `Sources/QuranCore/DownloadState.swift`
- Test: `Tests/QuranCoreTests/DownloadStateTests.swift`

A pure value-type machine. `URLSession` is wired to it in a later stage; nothing here touches the network, which is why it can be tested exhaustively now.

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import QuranCore

final class DownloadStateTests: XCTestCase {

    func testInitialStateIsNotDownloaded() {
        let s = DownloadState()
        XCTAssertEqual(s, .notDownloaded)
    }

    func testQueueThenStartThenProgress() {
        var s = DownloadState()
        s = s.applying(.queued)
        XCTAssertEqual(s, .queued)
        s = s.applying(.started)
        XCTAssertEqual(s, .downloading(progress: 0))
        s = s.applying(.progress(0.42))
        XCTAssertEqual(s, .downloading(progress: 0.42))
        s = s.applying(.finished(bytes: 1234))
        XCTAssertEqual(s, .downloaded(bytes: 1234))
    }

    func testProgressNeverGoesBackwards() {
        var s = DownloadState.downloading(progress: 0.8)
        s = s.applying(.progress(0.2))
        XCTAssertEqual(s, .downloading(progress: 0.8))
    }

    func testProgressNeverExceedsOne() {
        var s = DownloadState.downloading(progress: 0)
        s = s.applying(.progress(1.7))
        XCTAssertEqual(s, .downloading(progress: 1.0))
    }

    func testFailureFromAnyActiveState() {
        for start: DownloadState in [.queued, .downloading(progress: 0.5)] {
            XCTAssertEqual(start.applying(.failed("boom")), .failed("boom"))
        }
    }

    func testRetryClearsFailure() {
        let s = DownloadState.failed("boom").applying(.queued)
        XCTAssertEqual(s, .queued)
    }

    func testFinishedWhileNotQueuedIsIgnored() {
        XCTAssertEqual(DownloadState.notDownloaded.applying(.finished(bytes: 1)), .notDownloaded)
    }

    func testDeleteResetsToNotDownloaded() {
        let s = DownloadState.downloaded(bytes: 9).applying(.deleted)
        XCTAssertEqual(s, .notDownloaded)
    }

    func testDownloadedIsTerminalUntilDeleted() {
        let s = DownloadState.downloaded(bytes: 9).applying(.progress(0.5))
        XCTAssertEqual(s, .downloaded(bytes: 9))
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter DownloadStateTests` → FAIL (`cannot find 'DownloadState'`).

- [ ] **Step 3: Implement `Sources/QuranCore/DownloadState.swift`**

```swift
import Foundation

public enum DownloadState: Equatable, Sendable {
    case notDownloaded
    case queued
    case downloading(progress: Double)
    case downloaded(bytes: Int)
    case failed(reason: String)

    public enum Event: Equatable, Sendable {
        case queued, started, progress(Double), finished(bytes: Int),
             failed(String), deleted
    }

    /// Returns the next state, or `self` when the event is not legal from here.
    public func applying(_ event: Event) -> DownloadState {
        switch (self, event) {
        case (_, .deleted):
            return .notDownloaded
        case (.queued, .started):
            return .downloading(progress: 0)
        case (_, .queued) where self == .failed(reason: reasonPlaceholder):
            return .queued
        case (.notDownloaded, .queued):
            return .queued
        case (.failed, .queued):
            return .queued
        case (.downloading(let p), .progress(let next)):
            return .downloading(progress: min(1.0, max(p, next)))
        case (.queued, .progress(let p)):
            return .downloading(progress: min(1.0, max(0, p)))
        case (.downloading, .progress(let p)):
            return .downloading(progress: min(1.0, max(0, p)))
        case (.queued, .finished(let bytes)), (.downloading, .finished(let bytes)):
            return .downloaded(bytes: bytes)
        case (.downloading, .failed(let reason)), (.queued, .failed(let reason)):
            return .failed(reason: reason)
        default:
            return self
        }
    }

    public var isDownloaded: Bool {
        if case .downloaded = self { return true }
        return false
    }
}

private let reasonPlaceholder = ""
```

> **Note for the implementer:** the `(_, .queued) where self == .failed(reason: reasonPlaceholder)` case is dead — it is kept out deliberately. Write the machine exactly as above but **delete that case** and rely on `(.failed, .queued)` which follows it. If both exist, the compiler will warn about an unreachable pattern; that warning is your signal you added it back.

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter DownloadStateTests` → all PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/QuranCore/DownloadState.swift Tests/QuranCoreTests/DownloadStateTests.swift
git commit -m "feat: download state machine with monotonic progress"
```

---

## Task 5: Validation rules

**Files:**
- Create: `Sources/QuranCore/Validation.swift`
- Test: `Tests/QuranCoreTests/ValidationTests.swift`

Encodes the §2.1 landmines as executable rules so both the Python pipeline and the Swift runtime can refuse bad data.

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import QuranCore

final class ValidationTests: XCTestCase {

    func testValidTimingPasses() throws {
        try Validation.validate(ranges: Fixtures.fatihah, versesCount: 7)
    }

    func testCountMismatchIsRejected() {
        XCTAssertThrowsError(
            try Validation.validate(ranges: Fixtures.fatihah, versesCount: 8)
        ) { error in
            guard case Validation.Error.countMismatch(let got, let want) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(got, 7); XCTAssertEqual(want, 8)
        }
    }

    func testEmptyAudioIsRejected() {
        XCTAssertThrowsError(
            try Validation.validate(fileSize: 0)
        ) { error in
            guard case Validation.Error.emptyAudio = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }

    func testNonPositiveRangeIsRejected() {
        XCTAssertThrowsError(
            try Validation.validate(ranges: [[100, 100]], versesCount: 1)
        )
    }

    func testAscendingOrderIsRequired() {
        XCTAssertThrowsError(
            try Validation.validate(ranges: [[0, 100], [50, 200]], versesCount: 2)
        )
    }

    func testNegativeUpstreamDurationIsNotConsulted() {
        // Documented landmine: upstream reports duration:-35850 for 2:234.
        // Our own computation must stay positive regardless.
        let d = TimingLookup.durationMs(ofAyah: 1, in: [[0, 6300]])
        XCTAssertEqual(d, 6300)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter ValidationTests` → FAIL (`cannot find 'Validation'`).

- [ ] **Step 3: Implement `Sources/QuranCore/Validation.swift`**

```swift
import Foundation

public enum Validation {
    public enum Error: Swift.Error, Equatable {
        case countMismatch(got: Int, want: Int)
        case emptyAudio
        case nonPositiveRange(at: Int)
        case nonAscending(at: Int)
        case malformedRange(at: Int)
    }

    /// ranges[i] must be [start, end] with start < end, ascending across i,
    /// and exactly `versesCount` entries.
    public static func validate(ranges: [[Int]], versesCount: Int) throws {
        guard ranges.count == versesCount else {
            throw Error.countMismatch(got: ranges.count, want: versesCount)
        }
        for (i, r) in ranges.enumerated() {
            guard r.count == 2 else { throw Error.malformedRange(at: i) }
            guard r[1] > r[0] else { throw Error.nonPositiveRange(at: i) }
            if i > 0, r[0] < ranges[i - 1][0] {
                throw Error.nonAscending(at: i)
            }
        }
    }

    public static func validate(fileSize: Int64) throws {
        guard fileSize > 0 else { throw Error.emptyAudio }
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter ValidationTests` → PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/QuranCore/Validation.swift Tests/QuranCoreTests/ValidationTests.swift
git commit -m "feat: payload validation encoding upstream data landmines"
```

---

## Task 6: History store (streak, khatma, listed)

**Files:**
- Create: `Sources/QuranCore/History.swift`
- Test: `Tests/QuranCoreTests/HistoryTests.swift`

Powers Activity, Streak, Khatma, Listed/Not Yet and Recently listened (spec §3.6). Deterministic clock injected as a parameter — never call `Date()` inside a testable function.

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import QuranCore

final class HistoryTests: XCTestCase {

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d; c.hour = 12
        return Calendar(identifier: .gregorian).date(from: c)!
    }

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

    func testStreakZeroWhenTodayNotListened() {
        let log = [History.Entry(day: day(2026, 9, 24), chapter: 36, seconds: 600)]
        XCTAssertEqual(History.streak(log: log, today: day(2026, 9, 25)), 0)
    }

    func testStreakIgnoresSubThresholdDays() {
        // below the 60s minimum, a day does not count at all
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 10),
        ]
        XCTAssertEqual(History.streak(log: log, today: day(2026, 9, 25)), 0)
    }

    func testListedThresholdIsSixtyPercent() {
        let durations = [36: 1000]
        XCTAssertTrue(History.isListed(chapter: 36, seconds: 600, durations: durations))
        XCTAssertFalse(History.isListed(chapter: 36, seconds: 599, durations: durations))
        // unknown duration -> not listed, never crashes
        XCTAssertFalse(History.isListed(chapter: 1, seconds: 999_999, durations: durations))
    }

    func testKhatmaPercent() {
        // target = 2000s total across the khatma
        XCTAssertEqual(History.khatmaPercent(seconds: 500, target: 2000), 25)
        XCTAssertEqual(History.khatmaPercent(seconds: 0, target: 2000), 0)
        // divide by zero and over-100 are both clamped
        XCTAssertEqual(History.khatmaPercent(seconds: 500, target: 0), 0)
        XCTAssertEqual(History.khatmaPercent(seconds: 9999, target: 2000), 100)
    }

    func testTotalSecondsSums() {
        let log = [
            History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 100),
            History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 50),
        ]
        XCTAssertEqual(History.totalSeconds(in: log), 150)
    }

    func testRoundTripThroughJSONL() throws {
        let log = [History.Entry(day: day(2026, 9, 25), chapter: 36, seconds: 100)]
        let text = try History.encode(log)
        XCTAssertEqual(try History.decode(text), log)
    }

    func testMalformedJSONLLineIsSkippedNotFatal() throws {
        let good = try History.encode([History.Entry(day: day(2026, 9, 25), chapter: 1, seconds: 1)])
        let text = "{not json\n" + good + "\n"
        XCTAssertEqual(try History.decode(text).count, 1)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter HistoryTests` → FAIL (`cannot find 'History'`).

- [ ] **Step 3: Implement `Sources/QuranCore/History.swift`**

```swift
import Foundation

public enum History {
    /// Minimum seconds in a day before it counts toward a streak.
    public static let streakMinimumSeconds = 60
    /// Fraction of a chapter that must be heard before it is "Listed".
    public static let listedThreshold = 0.6

    public struct Entry: Codable, Hashable, Sendable {
        public let day: Date
        public let chapter: Int
        public let seconds: Int
        public init(day: Date, chapter: Int, seconds: Int) {
            self.day = day; self.chapter = chapter; self.seconds = seconds
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// One JSON object per line. A bad line is skipped rather than fatal —
    /// a corrupt log must never stop the app from opening.
    public static func decode(_ text: String) throws -> [Entry] {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line in
                guard let data = line.data(using: .utf8) else { return nil }
                return try? decoder.decode(Entry.self, from: data)
            }
    }

    public static func encode(_ log: [Entry]) throws -> String {
        try log
            .map { String(data: try encoder.encode($0), encoding: .utf8)! }
            .joined(separator: "\n") + "\n"
    }

    /// Consecutive days ending today with at least `streakMinimumSeconds`.
    /// Time zone is supplied so this is testable and stable.
    public static func streak(log: [Entry], today: Date,
                              calendar: Calendar = Calendar(identifier: .gregorian)) -> Int {
        var secondsByDay: [Date: Int] = [:]
        for e in log {
            guard let d = calendar.startOfDay(for: e.day) as Date? else { continue }
            secondsByDay[d, default: 0] += e.seconds
        }
        guard let todayStart = calendar.startOfDay(for: today) as Date?,
              (secondsByDay[todayStart] ?? 0) >= streakMinimumSeconds else { return 0 }

        var count = 0
        var cursor = todayStart
        while let secs = secondsByDay[cursor], secs >= streakMinimumSeconds {
            count += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor)
            else { break }
            cursor = prev
        }
        return count
    }

    public static func isListed(chapter: Int, seconds: Int,
                                durations: [Int: Int]) -> Bool {
        guard let total = durations[chapter], total > 0 else { return false }
        return Double(seconds) / Double(total) >= listedThreshold
    }

    public static func khatmaPercent(seconds: Int, target: Int) -> Int {
        guard target > 0 else { return 0 }
        return min(100, max(0, Int((Double(seconds) / Double(target)) * 100)))
    }

    public static func totalSeconds(in log: [Entry]) -> Int {
        log.reduce(0) { $0 + $1.seconds }
    }

    public static func seconds(for chapter: Int, in log: [Entry]) -> Int {
        log.filter { $0.chapter == chapter }.reduce(0) { $0 + $1.seconds }
    }
}
```

> **Implementer note:** `calendar.startOfDay(for:)` returns `Date` (non-optional) in Swift — the `as Date?` cast and the `guard let` are unnecessary. Write it as:
> ```swift
> let d = calendar.startOfDay(for: e.day)
> secondsByDay[d, default: 0] += e.seconds
> ```
> and for today: `let todayStart = calendar.startOfDay(for: today)`. The test still passes, and the code compiles first time.

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter HistoryTests` → PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/QuranCore/History.swift Tests/QuranCoreTests/HistoryTests.swift
git commit -m "feat: history store with streak, khatma and listed thresholds"
```

---

## Task 7: Data source decoding

**Files:**
- Create: `Sources/QuranCore/QuranDataSource.swift`
- Test: `Tests/QuranCoreTests/QuranDataSourceTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import QuranCore

final class QuranDataSourceTests: XCTestCase {

    func testDecodesChaptersFixture() throws {
        let json = """
        [{"id":1,"name_simple":"Al-Fatihah","name_arabic":"الفاتحة",
          "translated_name":"The Opener","verses_count":7,
          "revelation_place":"makkah","pages":[1,1]}]
        """
        let out = try QuranDataSource.chapters(from: Data(json.utf8))
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].nameSimple, "Al-Fatihah")
        XCTAssertEqual(out[0].versesCount, 7)
    }

    func testDecodesTimingsFixture() throws {
        let json = """
        {"audio_url":"https://x/1.mp3","ranges":[[0,6300],[6300,16440]]}
        """
        let out = try QuranDataSource.timings(from: Data(json.utf8))
        XCTAssertEqual(out.ranges.count, 2)
        XCTAssertEqual(out.audioURL, "https://x/1.mp3")
    }

    func testChapterWithBadTimingCountIsRejectedNotSilentlyKept() throws {
        let json = """
        {"audio_url":"https://x/1.mp3","ranges":[[0,6300]]}
        """
        XCTAssertThrowsError(
            try QuranDataSource.timings(from: Data(json.utf8), versesCount: 7)
        )
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter QuranDataSourceTests` → FAIL.

- [ ] **Step 3: Implement `Sources/QuranCore/QuranDataSource.swift`**

```swift
import Foundation

public enum QuranDataSource {

    private struct TimingsFile: Decodable {
        let audio_url: String
        let ranges: [[Int]]
    }

    public static func chapters(from data: Data) throws -> [Surah] {
        try JSONDecoder().decode([Surah].self, from: data)
    }

    public static func timings(from data: Data) throws -> SurahTimings {
        let f = try JSONDecoder().decode(TimingsFile.self, from: data)
        return SurahTimings(ranges: f.ranges, audioURL: f.audio_url)
    }

    /// Validates against the declared verse count before returning.
    public static func timings(from data: Data, versesCount: Int) throws -> SurahTimings {
        let t = try timings(from: data)
        try Validation.validate(ranges: t.ranges, versesCount: versesCount)
        return t
    }

    public static func ayahs(from data: Data) throws -> [Int: [String]] {
        try JSONDecoder().decode([Int: [String]].self, from: data)
    }

    public static func translation(from data: Data) throws -> [Int: [String]] {
        try JSONDecoder().decode([Int: [String]].self, from: data)
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run: `swift test --filter QuranDataSourceTests` → PASS.

- [ ] **Step 5: Run the whole suite**

Run: `swift test`
Expected: all targets pass, including `ImportGuardTests`.

- [ ] **Step 6: Commit**

```bash
git add Sources/QuranCore/QuranDataSource.swift Tests/QuranCoreTests/QuranDataSourceTests.swift
git commit -m "feat: typed decoding of bundled quran data"
```

---

## Task 8: Python pipeline — fetch and validate

**Files:**
- Create: `Scripts/fetch_data.py`
- Test: `Scripts/test_fetch_data.py`

- [ ] **Step 1: Write the failing test**

Create `Scripts/test_fetch_data.py`:

```python
import unittest
from fetch_data import validate_reciter, strip_timings, SIZE_BUDGET_MB

class TestValidation(unittest.TestCase):
    def test_count_mismatch_rejected(self):
        rec = {"id": 7, "name": "Mishari", "style": None, "chapters": {
            "1": {"ranges": [[0, 100]], "file_size": 1000, "verses_count": 7}}}
        with self.assertRaises(ValueError) as ctx:
            validate_reciter(rec)
        self.assertIn("count mismatch", str(ctx.exception))

    def test_zero_byte_audio_rejected(self):
        rec = {"id": 6, "name": "Husary", "style": None, "chapters": {
            "1": {"ranges": [[0, 1], [1, 2], [2, 3], [3, 4], [4, 5], [5, 6], [6, 7]],
                  "file_size": 0, "verses_count": 7}}}
        with self.assertRaises(ValueError):
            validate_reciter(rec)

    def test_negative_duration_is_ignored_not_fatal(self):
        # upstream reports duration:-35850 for 2:234; we never read it
        raw = [{"timestamp_from": 0, "timestamp_to": 6300, "duration": -35850}]
        self.assertEqual(strip_timings(raw), [[0, 6300]])

    def test_strip_reduces_payload(self):
        raw = [{"timestamp_from": i, "timestamp_to": i + 10, "duration": 10,
                "segments": [[1, i, i + 10]]} for i in range(0, 1000, 10)]
        stripped = strip_timings(raw)
        self.assertEqual(len(stripped), 100)
        self.assertLess(len(str(stripped)), len(str(raw)))

    def test_budget_constant_is_sane(self):
        self.assertLess(SIZE_BUDGET_MB, 25)

if __name__ == "__main__":
    unittest.main()
```

- [ ] **Step 2: Run to verify failure**

Run: `cd Scripts && python3 -m unittest test_fetch_data -v`
Expected: `ModuleNotFoundError: No module named 'fetch_data'`

- [ ] **Step 3: Implement `Scripts/fetch_data.py` skeleton**

Create with imports, constants and function signatures, no bodies beyond `raise NotImplementedError`:

```python
#!/usr/bin/env python3
"""Fetch, validate and emit the Quran dataset bundled into the app.

Validation happens here, once, at build time -- the app never has to defend
against upstream breakage at runtime. See spec section 2.1.
"""
import json
import os
import sys
import time
import urllib.request

API = "https://api.quran.com/api/v4"
UA = {"User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)"}
OUT_DIR = os.path.join(os.path.dirname(__file__), "..", "QuranData")
SIZE_BUDGET_MB = 25

def get(path, retries=4): ...
def strip_timings(raw): ...
def validate_reciter(rec): ...
def fetch_chapters(): ...
def fetch_ayahs(): ...
def fetch_translation(tid=19): ...
def fetch_reciters(): ...
def fetch_timings(reciter_id): ...
def main(): ...
```

- [ ] **Step 4: Implement `get` and `strip_timings`**

Replace those two stubs:

```python
def get(path, retries=4):
    """GET with a browser UA (the API 403s default urllib) and retry."""
    url = path if path.startswith("http") else f"{API}{path}"
    last = None
    for attempt in range(retries):
        try:
            req = urllib.request.Request(url, headers=UA)
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.load(r)
        except Exception as exc:            # noqa: BLE001 - retried, then raised
            last = exc
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"GET {url} failed after {retries} tries: {last}")


def strip_timings(raw):
    """Keep only [startMs, endMs] per ayah.

    Upstream `duration` is wrong (negative on many ayahs) and `segments` word
    indices restart mid-ayah -- neither is used here. Stripping segments takes
    a chapter from ~173KB to ~5KB.
    """
    return [[int(t["timestamp_from"]), int(t["timestamp_to"])] for t in raw]
```

- [ ] **Step 5: Implement `validate_reciter`**

```python
def validate_reciter(rec):
    """Raise if this reciter's data violates a spec 2.1 landmine rule."""
    chapters = rec["chapters"]
    if not chapters:
        raise ValueError(f"reciter {rec['id']} has no usable chapters")
    bad = 0
    for cid, ch in chapters.items():
        want = ch["verses_count"]
        got = len(ch["ranges"])
        if got != want:
            raise ValueError(
                f"reciter {rec['id']} chapter {cid}: count mismatch {got} != {want}")
        if ch["file_size"] <= 0:
            raise ValueError(
                f"reciter {rec['id']} chapter {cid}: empty audio (file_size=0)")
        prev = None
        for i, (start, end) in enumerate(ch["ranges"]):
            if end <= start:
                raise ValueError(
                    f"reciter {rec['id']} ch{cid} ayah {i+1}: non-positive range")
            if prev is not None and start < prev:
                raise ValueError(
                    f"reciter {rec['id']} ch{cid} ayah {i+1}: not ascending")
            prev = start
        bad += 0
    return True
```

- [ ] **Step 6: Run to verify pass**

Run: `cd Scripts && python3 -m unittest test_fetch_data -v`
Expected: 5 tests, all `ok`.

- [ ] **Step 7: Commit**

```bash
git add Scripts/
git commit -m "feat: data pipeline validation for spec 2.1 landmines"
```

---

## Task 9: Pipeline — emit the bundled dataset

**Files:**
- Modify: `Scripts/fetch_data.py` (add the fetch/emission functions)

- [ ] **Step 1: Implement `fetch_chapters`**

```python
def fetch_chapters():
    data = get("/chapters?language=en")["chapters"]
    return [{
        "id": c["id"],
        "name_simple": c["name_simple"],
        "name_arabic": c["name_arabic"],
        "translated_name": c["translated_name"]["name"],
        "verses_count": c["verses_count"],
        "revelation_place": c["revelation_place"],
        "pages": c["pages"],
    } for c in data]
```

- [ ] **Step 2: Implement `fetch_ayahs`**

```python
def fetch_ayahs():
    """{surah_id: [text, ...]} for all 6236 ayahs."""
    out = {}
    for cid in range(1, 115):
        verses = get(f"/quran/verses/uthmani?chapter_number={cid}")["verses"]
        out[str(cid)] = [v["text_uthmani"].strip() for v in verses]
        print(f"  ayahs {cid}/114", end="\r")
    print()
    return out
```

- [ ] **Step 3: Implement `fetch_translation`**

```python
def fetch_translation(tid=19):
    """{surah_id: [text, ...]} -- M. Pickthall, verified ~1.6MB total."""
    out = {}
    for cid in range(1, 115):
        rows = get(f"/quran/translations/{tid}?chapter_number={cid}")["translations"]
        out[str(cid)] = [r["text"].strip() for r in rows]
        print(f"  translation {cid}/114", end="\r")
    print()
    return out
```

- [ ] **Step 4: Implement `fetch_reciters` and `fetch_timings`**

```python
def fetch_reciters():
    recs = get("/resources/recitations?language=en")["recitations"]
    return [{"id": r["id"],
             "name": r["reciter_name"],
             "style": r.get("style")} for r in recs]


def fetch_timings(reciter_id):
    """{surah_id: {ranges, audio_url, file_size, verses_count}} for one reciter."""
    chapters = get("/chapters?language=en")["chapters"]
    meta = {str(c["id"]): c["verses_count"] for c in chapters}
    out = {}
    for cid in range(1, 115):
        payload = get(
            f"/chapter_recitations/{reciter_id}/{cid}?segments=true")
        af = payload.get("audio_file") or {}
        out[str(cid)] = {
            "ranges": strip_timings(af.get("timestamps") or []),
            "audio_url": af.get("audio_url", ""),
            "file_size": int(af.get("file_size") or 0),
            "verses_count": meta[str(cid)],
        }
        print(f"  reciter {reciter_id} ch{cid}/114", end="\r")
    print()
    return out
```

- [ ] **Step 5: Implement `main`**

```python
def _write(name, obj):
    path = os.path.join(OUT_DIR, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(obj, fh, ensure_ascii=False, separators=(",", ":"))
    return os.path.getsize(path)


def main():
    os.makedirs(os.path.join(OUT_DIR, "timings"), exist_ok=True)
    total = 0

    chapters = fetch_chapters()
    total += _write("chapters.json", chapters)
    print(f"chapters.json {total/1e6:.2f} MB")

    ayahs = fetch_ayahs()
    n = sum(len(v) for v in ayahs.values())
    assert n == 6236, f"expected 6236 ayahs, got {n}"
    total += _write("ayahs.json", ayahs)

    trans = fetch_translation()
    total += _write("translation.json", trans)

    reciters, kept = [], []
    for rec in fetch_reciters():
        try:
            chapters_map = fetch_timings(rec["id"])
            candidate = dict(rec, chapters=chapters_map)
            validate_reciter(candidate)
        except (ValueError, RuntimeError) as exc:
            print(f"  DROPPED reciter {rec['id']} ({rec['name']}): {exc}")
            continue
        reciters.append(rec)
        kept.append(rec["id"])
        print(f"  kept reciter {rec['id']} {rec['name']}")

    total += _write("reciters.json", reciters)
    for rid in kept:
        total += _write(f"timings/recitation-{rid}.json",
                        fetch_timings_compact(rid))

    mb = total / 1e6
    status = "OK" if mb <= SIZE_BUDGET_MB else "OVER BUDGET"
    print(f"\ntotal bundled payload: {mb:.2f} MB (budget {SIZE_BUDGET_MB}) {status}")
    if mb > SIZE_BUDGET_MB:
        sys.exit(1)


def fetch_timings_compact(rid):
    """Re-fetch as the exact shape QuranDataSource.timings(from:) expects."""
    src = fetch_timings(rid)
    return {cid: {"ranges": v["ranges"], "audio_url": v["audio_url"]}
            for cid, v in src.items()}
```

> **Implementer note:** `main` calls `fetch_timings` twice per reciter — once for validation, once for output. That doubles ~1200 requests. Refactor so the first pass's result is reused: keep `chapters_map` in a local dict and hand it to `_write`. Do this in the same step, not later.

- [ ] **Step 6: Run the full pipeline**

Run: `cd Scripts && python3 fetch_data.py`
Expected: reciters that return 0-byte audio are printed as `DROPPED`; final line reports a total under `25 MB`; exit code `0`.

- [ ] **Step 7: Verify output sizes**

Run:
```bash
du -sh QuranData && ls -la QuranData && ls QuranData/timings | head
```
Expected: `ayahs.json` ~1.5 MB, `QuranData/timings/` contains one file per *kept* reciter.

- [ ] **Step 8: Commit**

```bash
git add Scripts/fetch_data.py QuranData/
git commit -m "feat: fetch and emit validated bundled quran dataset"
```

---

## Task 10: Round-trip the real dataset through the Swift decoder

**Files:**
- Create: `Tests/QuranCoreTests/BundleRoundTripTests.swift`

This is the test that proves the Python pipeline and the Swift decoder agree — the highest-risk integration in Stage 1.

- [ ] **Step 1: Write the test**

```swift
import XCTest
@testable import QuranCore

final class BundleRoundTripTests: XCTestCase {
    private func data(_ relative: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("QuranData")
            .appendingPathComponent(relative)
        return try Data(contentsOf: root)
    }

    func testChaptersDecodeAndCount() throws {
        let chapters = try QuranDataSource.chapters(from: data("chapters.json"))
        XCTAssertEqual(chapters.count, 114)
        XCTAssertEqual(chapters[0].versesCount, 7)
        XCTAssertEqual(chapters[67].versesCount, 52)   // Al-Qalam
    }

    func testAyahTotalIs6236() throws {
        let ayahs = try QuranDataSource.ayahs(from: data("ayahs.json"))
        XCTAssertEqual(ayahs.values.reduce(0) { $0 + $1.count }, 6236)
    }

    func testEveryTimingMapMatchesItsVerseCount() throws {
        let chapters = try QuranDataSource.chapters(from: data("chapters.json"))
        let reciters = try JSONDecoder().decode([Reciter].self,
                                                from: data("reciters.json"))
        XCTAssertFalse(reciters.isEmpty, "no reciter survived validation")
        for rec in reciters {
            for surah in chapters {
                let rel = "timings/recitation-\(rec.id).json"
                guard let sub = try? JSONSerialization.jsonObject(
                    with: data(rel)) as? [String: [String: Any]],
                      let entry = sub[String(surah.id)] else {
                    XCTFail("reciter \(rec.id) missing surah \(surah.id)")
                    continue
                }
                let ranges = entry["ranges"] as? [[Int]] ?? []
                XCTAssertEqual(ranges.count, surah.versesCount,
                               "reciter \(rec.id) surah \(surah.id)")
                try Validation.validate(ranges: ranges,
                                        versesCount: surah.versesCount)
            }
        }
    }

    func testAudioUrlsAreAbsolute() throws {
        let reciters = try JSONDecoder().decode([Reciter].self,
                                                from: data("reciters.json"))
        let first = reciters[0]
        let rel = "timings/recitation-\(first.id).json"
        let obj = try JSONSerialization.jsonObject(with: data(rel))
            as! [String: [String: Any]]
        for (_, v) in obj {
            let url = v["audio_url"] as? String ?? ""
            XCTAssertTrue(url.hasPrefix("https://"), "bad url: \(url)")
        }
    }
}
```

- [ ] **Step 2: Run to verify failure (dataset absent)**

Run: `swift test --filter BundleRoundTripTests`
Expected: FAIL with a file-not-found error if `QuranData/` has not been generated yet.

- [ ] **Step 3: Run to verify pass after generation**

Run: `swift test`
Expected: all tests pass, `QuranData/` present.

- [ ] **Step 4: Commit**

```bash
git add Tests/QuranCoreTests/BundleRoundTripTests.swift
git commit -m "test: round-trip real dataset through swift decoder"
```

---

## Task 11: Gate the whole stage

- [ ] **Step 1: Run the complete suite**

Run: `swift test 2>&1 | tail -20`
Expected: `Executed N tests, with 0 failures` — and the `ImportGuardTests` target passes.

- [ ] **Step 2: Confirm no Apple-only import crept in**

Run:
```bash
grep -rn "import UIKit\|import AVFoundation\|import SwiftUI\|import WidgetKit\|import Combine" Sources/ && echo "FAIL" || echo "OK"
```
Expected: `OK`

- [ ] **Step 3: Confirm payload budget**

Run: `du -sm QuranData | cut -f1`
Expected: a number ≤ 25.

- [ ] **Step 4: Confirm the pipeline is reproducible**

Run: `cd Scripts && python3 -m unittest test_fetch_data -v`
Expected: 5 tests, `OK`.

- [ ] **Step 5: Final commit**

```bash
git add -A
git commit -m "feat(stage-1): foundation - validated dataset + testable quran core"
```

---

## Self-review

**Spec coverage (Stage 1 only):** §2 sources → Task 8/9; §2.1 landmines → Task 5 + Task 8 (`strip_timings`, `validate_reciter`); §2.2 payload budget → Task 9/11; §3.1 `Core` module → Tasks 1–7; §3.3 sync algorithm → Task 2; §3.6 history store → Task 6; §11 data generation script → Tasks 8–9; §12 Linux test suite → Tasks 1–11.

**Not in this plan (intentionally):** all UI, `AVPlayer`, widgets, `DownloadManager`'s `URLSession` wiring, resume/settings persistence. Those are Stages 2–4 and each gets its own plan.

**Placeholder scan:** `fetch_data.py`'s skeleton uses `...` stubs in Task 8 Step 3 — every stub is filled by Steps 4–5 of the same task, and Task 9 fills the rest. No step ships an unfilled function.

**Type consistency:** `SurahTimings(ranges:audioURL:)` is constructed in Task 7 and read as `.ranges`/`.audioURL` in Tasks 2 and 10. `DownloadState.Event` cases used in tests match those defined in Task 4. `History.Entry(day:chapter:seconds:)` is identical in Task 6 tests and implementation.
