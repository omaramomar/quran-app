import Combine
import Foundation
import QuranCore
import UIKit

/// Accumulates listening time and persists it to the append-only JSONL log
/// (spec §3.6).
///
/// One second is added per timer fire *while the engine reports playback*, so
/// a skipped or buffered track never inflates the count. The engine is read as
/// a projection — this never touches `AVPlayer`, which is what keeps spec
/// §3.2's "one reader" rule intact.
///
/// The timer runs for the life of the process rather than starting and
/// stopping with playback: starting and stopping is where the second before a
/// pause gets lost, and a one-hertz no-op timer costs nothing measurable.
@MainActor
final class HistoryRecorder: ObservableObject {

    /// Merged in-memory log. Published so Home, Activity, Khatma and
    /// Listed/Not Yet re-render on their own without being poked.
    @Published private(set) var log: [History.Entry] = []

    /// Spec §3.6: rotate the file rather than let it grow without bound.
    static let rotationBytes = 5 * 1024 * 1024
    /// Entries kept when rotating — roughly ten years of daily use.
    static let rotationEntries = 5_000

    private static let flushInterval = 30

    private let url: URL
    private let engine: PlaybackEngine
    private let calendar: Calendar

    /// Seconds recorded but not yet written to disk. Held separately from
    /// `log` so a flush appends exactly once.
    private var pending: [History.Entry] = []
    private var recordedSinceFlush = 0
    private var timer: Timer?
    private var backgroundObserver: NSObjectProtocol?

    init(engine: PlaybackEngine, url: URL = Storage.historyURL, calendar: Calendar = Calendar(identifier: .gregorian)) {
        self.engine = engine
        self.url = url
        self.calendar = calendar

        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var merged: [History.Entry] = []
        for entry in History.decode(text) {
            Self.merge(entry, into: &merged, calendar: calendar)
        }
        log = merged
        // Everything stored is initialised above, so `self` can now be
        // captured — weakly, so a repeating timer can never keep the recorder
        // alive if ownership ever changes.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.flush() }
        }
    }

    // MARK: - Time

    private func tick() {
        guard engine.isPlaying, let chapter = engine.chapter else {
            // Not playing: make sure the disk is current rather than leaving
            // the last half-minute of a sitting unwritten.
            flush()
            return
        }

        let entry = History.Entry(
            day: calendar.startOfDay(for: Date()),
            chapter: chapter,
            seconds: 1,
            reciter: engine.reciterID ?? 0
        )
        Self.merge(entry, into: &log, calendar: calendar)
        Self.merge(entry, into: &pending, calendar: calendar)

        recordedSinceFlush += 1
        if recordedSinceFlush >= Self.flushInterval {
            flush()
        }
    }

    /// Adds `entry` to `list`, folding it into an existing row for the same
    /// day, surah and reciter. The whole log is built this way, which is why
    /// loading can be a plain fold over decoded lines.
    private static func merge(_ entry: History.Entry,
                              into list: inout [History.Entry],
                              calendar: Calendar) {
        if let index = list.firstIndex(where: {
            $0.chapter == entry.chapter
                && $0.reciter == entry.reciter
                && calendar.isDate($0.day, inSameDayAs: entry.day)
        }) {
            let existing = list[index]
            list[index] = History.Entry(
                day: existing.day,
                chapter: existing.chapter,
                seconds: existing.seconds + entry.seconds,
                reciter: existing.reciter
            )
        } else {
            list.append(entry)
        }
    }

    // MARK: - Persistence

    /// Appends the pending rows. Called from the timer, on backgrounding, and
    /// before any screen reads the file.
    private func flush() {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending = []
        recordedSinceFlush = 0

        guard let payload = try? History.encode(batch) else {
            // A failed encode must not drop the seconds: put them back so the
            // next flush retries rather than silently losing them.
            for entry in batch { Self.merge(entry, into: &pending, calendar: calendar) }
            return
        }
        if appendToFile(payload) {
            rotateIfNeeded()
        } else {
            // Same rule for a failed write — and here the stakes are higher,
            // because the tempting "recovery" of rewriting the file would
            // replace the entire history with this one batch, turning a lost
            // append into a lost log.
            for entry in batch { Self.merge(entry, into: &pending, calendar: calendar) }
        }
    }

    /// Returns false when the append did not land, so the caller can retry it
    /// later. The only recovery trusted here is *retry*: if the handle will
    /// not open or the write throws, the file is left exactly as it was.
    private func appendToFile(_ payload: String) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (try? payload.write(to: url, atomically: true, encoding: .utf8)) != nil
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(payload.utf8))
            return true
        } catch {
            return false
        }
    }

    private func rotateIfNeeded() {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int,
              size > Self.rotationBytes,
              !log.isEmpty
        else { return }

        let kept = Array(log.suffix(Self.rotationEntries))
        guard let text = try? History.encode(kept) else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    deinit {
        timer?.invalidate()
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
    }

    // MARK: - Queries (delegated to the Linux-tested `History`)

    func totalSeconds() -> Int { History.totalSeconds(in: log) }

    func recent(_ limit: Int) -> [History.RecentItem] { History.recent(log, limit: limit) }

    func khatmaPercent(target: Int) -> Int {
        History.khatmaPercent(seconds: totalSeconds(), target: target)
    }

    /// The target 100% is measured against: a stored goal if there is one,
    /// the active reciter's full mushaf otherwise.
    ///
    /// `nil` in settings means "the active reciter's mushaf", resolved here so
    /// Home and Activity can never disagree about what 100% means. The stored
    /// value is passed in rather than read — settings belong to
    /// `AppEnvironment` — so the *rule* still has exactly one home even though
    /// the state lives somewhere else.
    func khatmaTargetSeconds(stored: Int?, reciterTotalSeconds: Int) -> Int {
        stored ?? reciterTotalSeconds
    }

    /// Consecutive days through today. The recorder's own calendar is passed
    /// so a day boundary is drawn the same way here as it was when the entry
    /// was written, rather than trusting the default the Core function would
    /// otherwise pick.
    func streak() -> Int { History.streak(log: log, today: Date(), calendar: calendar) }

    func secondsByReciter() -> [Int: Int] { History.secondsByReciter(in: log) }

    func topReciters(limit: Int) -> [(reciter: Int, seconds: Int)] {
        History.topReciters(limit: limit, in: log)
    }

    func topChapters(limit: Int) -> [(chapter: Int, seconds: Int)] {
        History.topChapters(limit: limit, in: log)
    }

    /// Every chapter that has reached the *Listed* threshold.
    ///
    /// The threshold's denominator is the active reciter's length, but the
    /// listening counted is **any** reciter's: having heard Al-Baqarah is not
    /// undone by choosing a different reciter, and Activity reports a single
    /// `{n}/114` ring, not one per reciter.
    ///
    /// The bundle carries durations in **milliseconds** while the log counts
    /// seconds, so the conversion happens here rather than at each call site:
    /// getting it wrong somewhere else would silently make every surah
    /// permanently "Not Yet" instead of failing visibly.
    ///
    /// The set is built in **one** pass over the log. `History.isListed` asks
    /// for a single chapter's total, and asking 114 times walks the log 114
    /// times — on All Surahs, which re-evaluates with every tick of the
    /// position stream, that is millions of comparisons a second for a number
    /// that changes at most once a minute. The threshold rule itself is still
    /// `History.isListed`, so "Listed" has exactly one definition.
    func listedChapters(durationsMs: [Int: Int]) -> Set<Int> {
        var secondsByChapter: [Int: Int] = [:]
        for entry in log {
            secondsByChapter[entry.chapter, default: 0] += entry.seconds
        }

        let durations = durationsMs.mapValues { $0 / 1000 }
        return Set(durations.keys.filter { chapter in
            History.isListed(chapter: chapter,
                             seconds: secondsByChapter[chapter, default: 0],
                             durations: durations)
        })
    }
}
