import Foundation

/// Pure mapping between audio time and ayah position.
///
/// These are the only functions allowed to interpret a timing map. Everything
/// else — the reading view, the scrubber, the widgets — receives an already
/// resolved ayah number. That is what keeps the whole UI in sync off one
/// stream (spec 3.2).
///
/// `ranges` is `[startMs, endMs]` per ayah, index 0 == ayah 1, ascending.
public enum TimingLookup {

    /// The 1-based ayah containing `ms`. Input outside the map clamps to the
    /// nearest end, so a clock that overshoots at the end of a surah still
    /// highlights the last ayah instead of losing it.
    public static func ayah(atMs ms: Int, in ranges: [[Int]]) -> Int {
        guard let first = ranges.first, first.count == 2 else { return 0 }
        if ms < first[0] { return 1 }

        // Binary search for the last range whose start <= ms.
        var lo = 0
        var hi = ranges.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if ranges[mid][0] <= ms {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo + 1
    }

    /// Start timestamp of a 1-based ayah, or nil when out of bounds.
    /// This is the target of every "jump to ayah" seek.
    public static func startMs(ofAyah ayah: Int, in ranges: [[Int]]) -> Int? {
        guard ayah >= 1, ayah <= ranges.count else { return nil }
        return ranges[ayah - 1][0]
    }

    /// Length of an ayah in milliseconds, always computed as end - start.
    ///
    /// The upstream API exposes a `duration` field that is negative on many
    /// ayahs (e.g. 2:234 reports -35850). It is never read anywhere in this
    /// package.
    public static func durationMs(ofAyah ayah: Int, in ranges: [[Int]]) -> Int? {
        guard ayah >= 1, ayah <= ranges.count else { return nil }
        let range = ranges[ayah - 1]
        return max(0, range[1] - range[0])
    }

    /// The word number of the segment containing `ms`, or nil.
    ///
    /// Upstream segment word-numbers restart partway through a long ayah (in
    /// 2:235 the sequence 18,19,20 appears twice), so segments are matched by
    /// *containment* rather than indexed by word number. Where segments
    /// overlap — which happens exactly at a boundary where one word ends and
    /// the next begins — the later segment in array order wins, because
    /// segments are emitted in start order and the newer word has already
    /// begun by then.
    public static func wordIndex(atMs ms: Int, segments: [[Double]]) -> Int? {
        var matched: Int?
        for segment in segments where segment.count == 3 {
            let word = Int(segment[0])
            if ms >= Int(segment[1]), ms <= Int(segment[2]) {
                matched = word
            }
        }
        return matched
    }
}
