import Foundation

/// Maps one ayah's reciter segments onto the tokens the reading view draws.
///
/// The two index spaces are closer than they first look, because Swift does
/// not split text on codepoints. `split(separator: " ")` walks grapheme
/// clusters: a combining waqf mark (ۖ, ۚ, …) refuses to break from the space
/// in front of it, so `" ۖ"` is one cluster, does not equal the separator
/// `" "`, and glues itself onto the end of the previous word's token. Only
/// two kinds of pure-mark tokens exist in the bundled text — one opening an
/// ayah (214 of 6,236) and `۩` (U+06E9, a symbol rather than a combining
/// mark, which therefore keeps its own cluster: 15 ayahs). The reciter's
/// segments, by contrast, number words: no timing file has ever timed a
/// mark.
///
/// Three regimes, measured over the bundled dataset (reciter 2):
///
/// * Segment count equals token count and no token is pure mark (5,382
///   ayahs): segments arrive in recitation order and the text reads in
///   recitation order, so position *is* the word — light token `i` for
///   segment `i`. Upstream's word numbers demonstrably lie for eight of
///   these ayahs (2:28 numbers its 13 words 3,2,3,4,…,13; 33:15 starts at 3
///   and repeats), and text order cannot lie.
/// * Everything else (854 ayahs): position is unusable — the counts do not
///   match, or a pure-mark token sits in the way — so the word number is the
///   only signal left. It is trusted only while it starts at 1, never runs
///   backwards (upstream restarts mid-ayah: 2:235 emits 18,19,20 twice), and
///   stays within the ayah's word count. The first entry that fails any of
///   those ends the run: after a restart every later number is ambiguous,
///   not just the one that broke the sequence.
/// * `nil` where neither signal holds (111 ayahs — numbering that does not
///   start at 1 over a count that does not match). No highlight beats a
///   wrong highlight (spec §7).
///
/// The rule this replaces — "light positionally when the counts happen to
/// match" — was right for the first group, dark for all 848 of the others,
/// and lit a sajdah mark, shifting every later word by one, for the six
/// ayahs that open with a mark and happen to count-match. This type keeps
/// the first group exactly, fully recovers 360 of the dark ayahs and partly
/// recovers 383 more, and never lights decoration.
public struct AyahWordMap {
    /// The ayah's display tokens, whitespace split, marks included.
    public let tokens: [String]

    /// The reciter's segments for this ayah, held so `activeToken(atMs:)`
    /// can apply the same containment rule as `TimingLookup.wordIndex`.
    private let segments: [[Double]]

    /// Segment index → display token index; `nil` where neither regime
    /// above could vouch for the segment. Parallel to `segments` by
    /// construction.
    private let trusted: [Int?]

    public init(text: String, segments: [[Double]]) {
        tokens = text.split(separator: " ").map(String.init)
        self.segments = segments

        // Where each recited word lives in `tokens`: entry `w - 1` is the
        // display index of word `w`. Pure-mark tokens are decoration — not
        // words, never lit, never an entry here.
        var wordPositions: [Int] = []
        for (index, token) in tokens.enumerated() where !Self.isMark(token) {
            wordPositions.append(index)
        }

        var map = [Int?](repeating: nil, count: segments.count)
        let pureMarkInTheWay = tokens.contains(where: Self.isMark)

        if segments.count == tokens.count, !pureMarkInTheWay {
            // Regime 1 — see the type doc: order is the sound signal here,
            // upstream's word numbers are not.
            for index in map.indices {
                map[index] = index
            }
        } else {
            // Regime 2 — the word number is the only signal left, and only
            // while it behaves.
            var previousWord = 0
            for (index, segment) in segments.enumerated() {
                guard segment.count == 3 else { continue }
                let word = Int(segment[0])
                let isFirst = previousWord == 0
                guard word >= 1,
                      word <= wordPositions.count,
                      isFirst ? word == 1 : word >= previousWord
                else { break }
                map[index] = wordPositions[word - 1]
                previousWord = word
            }
        }
        trusted = map
    }

    /// Display index of the word being recited at `ms`, or `nil` — a timing
    /// gap, an untrusted segment, or a segment this map never saw.
    ///
    /// Containment and the tie-break — where two segments both contain the
    /// instant, the later one in array order wins — mirror
    /// `TimingLookup.wordIndex` exactly, so where both functions return an
    /// answer they name the same token;
    /// `testTimingLookupAndTheWordMapNeverDisagree` pins that over the whole
    /// bundled dataset, excluding only the eight ayahs where upstream's
    /// numbers contradict the text and this map deliberately follows the
    /// text instead.
    public func activeToken(atMs ms: Int) -> Int? {
        var containing: Int?
        for (index, segment) in segments.enumerated() where segment.count == 3 {
            if ms >= Int(segment[1]), ms <= Int(segment[2]) {
                containing = index
            }
        }
        guard let containing else { return nil }
        return trusted[containing]
    }

    /// Display index the given segment index maps to, or `nil` when neither
    /// regime could vouch for it.
    public func tokenIndex(forSegmentAt index: Int) -> Int? {
        guard trusted.indices.contains(index) else { return nil }
        return trusted[index]
    }

    /// Number of segments this map could trust — what coverage tests assert
    /// against, since a map that trusts nothing would be trivially safe.
    public var trustedSegmentCount: Int {
        trusted.compactMap { $0 }.count
    }

    /// `true` when a token is decoration (a waqf mark) rather than a word.
    ///
    /// Checked as a codepoint range — U+06D4 (Arabic full stop) plus
    /// U+06D6...U+06ED (small high/low marks, rub-el-hizb, the place of
    /// sajdah, small waw/yeh) — which classifies every standalone symbol in
    /// the bundled text; the test suite fails if the dataset ever grows one
    /// outside it.
    static func isMark(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        return token.allSatisfy { character in
            character.unicodeScalars.allSatisfy { scalar in
                let value = scalar.value
                return value == 0x06D4 || (0x06D6...0x06ED).contains(value)
            }
        }
    }
}
