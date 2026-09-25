import Foundation

/// The listening log behind Activity, Streak, Khatma, Listed/Not Yet and
/// Recently listened (spec 3.6).
///
/// Storage is append-only JSONL rather than SQLite: a year of entries is a few
/// hundred kilobytes, the format round-trips on Linux with no C bridging, and a
/// single bad line is skipped instead of poisoning the file.
public enum History {

    /// Minimum seconds in a day before that day counts toward a streak.
    public static let streakMinimumSeconds = 60

    /// Share of a surah that must be heard before it is "Listed".
    public static let listedThreshold = 0.6

    public struct Entry: Codable, Hashable, Sendable {
        public let day: Date
        public let chapter: Int
        public let seconds: Int
        /// The reciter these seconds were heard under (spec 3.6's tuple).
        /// Defaults to `0` = unknown so call sites and logs that predate the
        /// field keep working.
        public let reciter: Int

        public init(day: Date, chapter: Int, seconds: Int, reciter: Int = 0) {
            self.day = day
            self.chapter = chapter
            self.seconds = seconds
            self.reciter = reciter
        }
    }

    /// One row of Home's "Recently listened" grid.
    public struct RecentItem: Equatable, Hashable, Sendable {
        public let chapter: Int
        public let reciter: Int
        public let seconds: Int
        public let last: Date

        public init(chapter: Int, reciter: Int, seconds: Int, last: Date) {
            self.chapter = chapter
            self.reciter = reciter
            self.seconds = seconds
            self.last = last
        }
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// One JSON object per line. A malformed line is skipped, never fatal — a
    /// corrupted log must not stop the app from opening.
    public static func decode(_ text: String) -> [Entry] {
        let decoder = makeDecoder()
        return text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line in
                guard let data = line.data(using: .utf8) else { return nil }
                return try? decoder.decode(Entry.self, from: data)
            }
    }

    public static func encode(_ log: [Entry]) throws -> String {
        let encoder = makeEncoder()
        guard !log.isEmpty else { return "" }
        var lines: [String] = []
        lines.reserveCapacity(log.count)
        for entry in log {
            let data = try encoder.encode(entry)
            guard let line = String(data: data, encoding: .utf8) else { continue }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Consecutive days ending today with at least `streakMinimumSeconds`.
    ///
    /// If today is not listened yet the streak is 0 rather than yesterday's
    /// count — the number is "unbroken days through today", not "best run".
    /// `calendar` is a parameter so day boundaries are deterministic in tests.
    public static func streak(log: [Entry],
                              today: Date,
                              calendar: Calendar = Calendar(identifier: .gregorian)) -> Int {
        var secondsByDay: [Date: Int] = [:]
        for entry in log {
            let start = calendar.startOfDay(for: entry.day)
            secondsByDay[start, default: 0] += entry.seconds
        }

        let todayStart = calendar.startOfDay(for: today)
        guard let todaySeconds = secondsByDay[todayStart],
              todaySeconds >= streakMinimumSeconds else { return 0 }

        var count = 0
        var cursor = todayStart
        while let seconds = secondsByDay[cursor], seconds >= streakMinimumSeconds {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor)
            else { break }
            cursor = previous
        }
        return count
    }

    /// A surah counts as Listed once 60% of it has been heard. `durations`
    /// supplies each chapter's length — the caller passes the active
    /// reciter's, so a marginally longer recitation asks for marginally more
    /// listening — but the seconds themselves may come from any reciter.
    /// An unknown duration means "not listed" rather than a crash or a false yes.
    public static func isListed(chapter: Int,
                                seconds: Int,
                                durations: [Int: Int]) -> Bool {
        guard let total = durations[chapter], total > 0 else { return false }
        return Double(seconds) / Double(total) >= listedThreshold
    }

    /// Khatma completion percentage, clamped to 0...100 and total 0-safe.
    public static func khatmaPercent(seconds: Int, target: Int) -> Int {
        guard target > 0 else { return 0 }
        let percent = (Double(seconds) / Double(target)) * 100
        return min(100, max(0, Int(percent)))
    }

    public static func totalSeconds(in log: [Entry]) -> Int {
        log.reduce(0) { $0 + $1.seconds }
    }

    public static func seconds(for chapter: Int, in log: [Entry]) -> Int {
        log.filter { $0.chapter == chapter }.reduce(0) { $0 + $1.seconds }
    }

    /// Per-chapter totals, for the Listed/Not Yet and Surah Progress views.
    public static func secondsByChapter(in log: [Entry]) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for entry in log {
            out[entry.chapter, default: 0] += entry.seconds
        }
        return out
    }

    /// Seconds listened per reciter id — the source of Activity's
    /// "Most Listened" bar chart (spec 4).
    ///
    /// Entries with `reciter == 0` are skipped: that is the documented
    /// "unknown / predates the field" sentinel on `Entry`, and a bar for it
    /// would be a reciter nobody can name.
    public static func secondsByReciter(in log: [Entry]) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for entry in log where entry.reciter != 0 {
            out[entry.reciter, default: 0] += entry.seconds
        }
        return out
    }

    /// The `limit` most-listened chapters, ranked — Activity's
    /// "Most Listened Surahs" list (spec 4).
    ///
    /// Order: seconds descending, then chapter id ascending, so two surahs
    /// listened for exactly the same time always come back in mushaf order
    /// rather than in whatever order the dictionary happened to yield.
    ///
    /// Unlike `secondsByReciter`, entries with `reciter == 0` **are**
    /// counted: a chapter total is a chapter total regardless of who
    /// recited, and this must agree with `secondsByChapter(in:)`.
    /// A chapter whose total is 0 seconds is omitted — a zero-length bar
    /// carries no information in a ranked list.
    public static func topChapters(limit: Int, in log: [Entry]) -> [(chapter: Int, seconds: Int)] {
        guard limit > 0 else { return [] }
        return secondsByChapter(in: log)
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            .prefix(limit)
            .map { (chapter: $0.key, seconds: $0.value) }
    }

    /// The `limit` most-listened reciters, same ranking rule as
    /// `topChapters` but keyed by reciter id — Activity's "Most Listened"
    /// bar chart (spec 4).
    ///
    /// `reciter == 0` never appears here: `secondsByReciter` drops it at the
    /// source, and a total of 0 seconds is omitted for the same reason as in
    /// `topChapters`.
    public static func topReciters(limit: Int, in log: [Entry]) -> [(reciter: Int, seconds: Int)] {
        guard limit > 0 else { return [] }
        return secondsByReciter(in: log)
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            .prefix(limit)
            .map { (reciter: $0.key, seconds: $0.value) }
    }

    /// Distinct chapters ordered by when they were last heard, most recent
    /// first, with `seconds` aggregated across every sitting of that chapter.
    ///
    /// The log is append-only, so "most recent" is decided by **position in
    /// the log**, not by the `day` field alone: two sittings stamped with the
    /// same local day still have a defined order, and the later line wins.
    /// `day` alone would leave ties that depend on dictionary iteration order.
    public static func recent(_ log: [Entry], limit: Int) -> [RecentItem] {
        guard limit > 0, !log.isEmpty else { return [] }

        let secondsBy = secondsByChapter(in: log)
        var latest: [Int: Entry] = [:]
        for entry in log {
            if let current = latest[entry.chapter], entry.day < current.day { continue }
            latest[entry.chapter] = entry
        }

        var ordered: [RecentItem] = []
        var seen = Set<Int>()
        for entry in log.reversed() {
            guard seen.insert(entry.chapter).inserted,
                  let last = latest[entry.chapter] else { continue }
            ordered.append(
                RecentItem(chapter: entry.chapter,
                           reciter: last.reciter,
                           seconds: secondsBy[entry.chapter] ?? 0,
                           last: last.day)
            )
            if ordered.count == limit { break }
        }
        return ordered
    }
}
