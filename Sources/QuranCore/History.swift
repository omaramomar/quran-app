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

        public init(day: Date, chapter: Int, seconds: Int) {
            self.day = day
            self.chapter = chapter
            self.seconds = seconds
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

    /// A surah counts as Listed once 60% of it has been heard for the active
    /// reciter. An unknown duration means "not listed" rather than a crash or
    /// a false yes.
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
}
