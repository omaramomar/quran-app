import XCTest
@testable import QuranCore

/// Word highlight over the *committed* dataset (spec §7).
///
/// These are the tests that would have caught the highlight silently
/// misreading the mushaf: they assert the reader — not the pipeline — can
/// map the exact `segments.json` the repo ships, because the reader is what
/// runs on the device.
///
/// They deliberately run in real Swift. Python's codepoint `.split()` and
/// Swift's grapheme `split(separator: " ")` disagree on every waqf mark that
/// follows a space — the mark glues onto the previous word in Swift and
/// stands alone in Python — and a measurement taken with the wrong one
/// reported 45% of the mushaf as unlit when the app actually lit 86% of it.
/// Regime 1 in `AyahWordMap` exists because of that difference.
final class AyahWordMapTests: XCTestCase {

    /// Package root, derived from this file's own path (same trick the rest
    /// of the suite uses, so it works from any working directory).
    private static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private struct SegmentsFile: Decodable {
        let reciter: Int
        let chapters: [String: [[[Double]]]]
    }

    private struct Chapter {
        let number: Int
        let texts: [String]
        let segments: [[[Double]]]
    }

    /// `ayahs.json` and `segments.json` joined per chapter, in mushaf order.
    /// Decoded fresh per call rather than cached in a static: Swift 6
    /// forbids shared mutable globals, and one decode (~260 ms) per test
    /// method is too cheap to be worth suppressing that for.
    private func bundledChapters() throws -> [Chapter] {
        let root = Self.packageRoot
        let ayahsData = try Data(contentsOf: root.appendingPathComponent("Resources/QuranData/ayahs.json"))
        let segmentsData = try Data(contentsOf: root.appendingPathComponent("Resources/QuranData/segments.json"))
        let ayahs = try JSONDecoder().decode([String: [String]].self, from: ayahsData)
        let segments = try JSONDecoder().decode(SegmentsFile.self, from: segmentsData)

        var built: [Chapter] = []
        for number in try XCTUnwrap(ayahs.keys.compactMap(Int.init).sorted(), "ayahs.json is empty") {
            built.append(Chapter(
                number: number,
                texts: try XCTUnwrap(ayahs["\(number)"], "ayahs.json has no chapter \(number)"),
                segments: try XCTUnwrap(segments.chapters["\(number)"], "segments.json has no chapter \(number)")
            ))
        }
        return built
    }

    /// The non-mark tokens of an ayah — the words as the reciter numbers them.
    private func words(of map: AyahWordMap) -> [String] {
        map.tokens.filter { !AyahWordMap.isMark($0) }
    }

    /// Whether the map's output can be checked against upstream's word
    /// numbers: always, except for positionally-mapped ayahs whose numbers
    /// contradict the text. Eight of those exist (2:28, 9:42, …), and there
    /// the map is *supposed* to follow the text — `AyahWordMap`'s type doc,
    /// regime 1 — so checking them against the numbers would be checking
    /// the lie.
    private func numbersAreCheckable(_ map: AyahWordMap, segments: [[Double]]) -> Bool {
        let positionallyMapped = segments.count == map.tokens.count
            && !map.tokens.contains(where: AyahWordMap.isMark)
        let numberingIsSane = segments.enumerated().allSatisfy { offset, segment in
            segment.count == 3 && Int(segment[0]) == offset + 1
        }
        return !positionallyMapped || numberingIsSane
    }

    // MARK: - Data safety

    /// Fail-loud if the dataset ever grows a standalone token the mark range
    /// does not classify: such a token would be counted as a word and shift
    /// every later word of its ayah by one, which is exactly the class of
    /// bug this file exists to prevent.
    func testEveryStandaloneSymbolTokenIsClassifiedAsMark() throws {
        var offenders = Set<String>()
        for chapter in try bundledChapters() {
            for text in chapter.texts {
                for token in text.split(separator: " ") {
                    let word = String(token)
                    if !word.contains(where: { $0.isLetter }), !AyahWordMap.isMark(word) {
                        offenders.insert(word)
                    }
                }
            }
        }
        XCTAssertTrue(
            offenders.isEmpty,
            "standalone tokens outside the waqf-mark range (would shift every later word): \(offenders.sorted())"
        )
    }

    /// The wrong-highlight guard, mushaf-wide: whatever gets lit is a
    /// recited word — never a waqf mark, never the sajdah symbol. This is
    /// the assertion the old count guard failed on six ayahs that open with
    /// a mark, and the assertion the pre-fix measurements were taken
    /// without.
    func testAMarkIsNeverLit() throws {
        var lit = 0
        for chapter in try bundledChapters() {
            for (index, text) in chapter.texts.enumerated() {
                let segments = chapter.segments[index]
                let map = AyahWordMap(text: text, segments: segments)
                for segmentIndex in segments.indices {
                    guard let display = map.tokenIndex(forSegmentAt: segmentIndex) else { continue }
                    lit += 1
                    XCTAssertFalse(
                        AyahWordMap.isMark(map.tokens[display]),
                        "\(chapter.number):\(index + 1) segment \(segmentIndex) lights decoration (\(map.tokens[display]))"
                    )
                }
            }
        }
        XCTAssertGreaterThan(lit, 7_000, "the sweep itself found nothing to light — data or map broke")
    }

    /// Whatever gets lit must be the token of the *word* the segment names,
    /// checked against a second, independent computation of where words
    /// live (filter the tokens; the map enumerates them). Off-by-ones
    /// between the two index spaces — words vs. tokens — fail here.
    func testEveryLitTokenIsAtItsWordsPosition() throws {
        for chapter in try bundledChapters() {
            for (index, text) in chapter.texts.enumerated() {
                let segments = chapter.segments[index]
                let map = AyahWordMap(text: text, segments: segments)
                guard numbersAreCheckable(map, segments: segments) else { continue }
                let words = words(of: map)
                for (segmentIndex, segment) in segments.enumerated() where segment.count == 3 {
                    guard let display = map.tokenIndex(forSegmentAt: segmentIndex) else { continue }
                    let word = Int(segment[0])
                    let location = "\(chapter.number):\(index + 1) segment \(segmentIndex)"
                    XCTAssertTrue(
                        words.indices.contains(word - 1),
                        "\(location) names word \(word), but the ayah has \(words.count)"
                    )
                    guard words.indices.contains(word - 1) else { continue }
                    XCTAssertEqual(
                        map.tokens[display], words[word - 1],
                        "\(location) lights \(map.tokens[display]) while word \(word) is \(words[word - 1])"
                    )
                }
            }
        }
    }

    // MARK: - Coverage

    /// The headline number: word highlight must actually reach nearly the
    /// whole mushaf. The rule this replaced lit 86% of ayahs positionally
    /// (six of them a sajdah mark) and left 848 dark; the two-regime map
    /// measures 92% fully lit over this data, with slack only for a data
    /// regeneration — not for a logic change.
    func testWordHighlightCoversAtLeastNineInTenAyahs() throws {
        var total = 0
        var fullyTrusted = 0
        for chapter in try bundledChapters() {
            for (index, text) in chapter.texts.enumerated() {
                total += 1
                let segments = chapter.segments[index]
                let map = AyahWordMap(text: text, segments: segments)
                if !segments.isEmpty, map.trustedSegmentCount == segments.count {
                    fullyTrusted += 1
                }
            }
        }
        XCTAssertGreaterThanOrEqual(
            fullyTrusted, total * 9 / 10,
            "only \(fullyTrusted) of \(total) ayahs get word highlight"
        )
    }

    /// Regime 1, pinned: whenever the counts match and no decoration token
    /// is in the way, the map must light positionally — that is what the
    /// old count guard did for these ayahs, it was correct for them, and
    /// eight of them have upstream word numbers that lie, so this path may
    /// never start consulting the numbers.
    func testAyahsThatMatchedPositionallyStillMapPositionally() throws {
        var checked = 0
        for chapter in try bundledChapters() {
            for (index, text) in chapter.texts.enumerated() {
                let segments = chapter.segments[index]
                let map = AyahWordMap(text: text, segments: segments)
                guard segments.count == map.tokens.count,
                      !map.tokens.contains(where: AyahWordMap.isMark)
                else { continue }
                checked += 1
                for segmentIndex in segments.indices {
                    XCTAssertEqual(
                        map.tokenIndex(forSegmentAt: segmentIndex), segmentIndex,
                        "\(chapter.number):\(index + 1) stopped mapping positionally at segment \(segmentIndex)"
                    )
                }
            }
        }
        XCTAssertGreaterThan(checked, 5_000, "the positional regime itself shrank — data changed shape")
    }

    // MARK: - Trust rules

    /// Upstream restarts the word numbering partway through some ayahs
    /// (2:235 emits 18,19,20 twice; 2:35 restarts at 12 after reaching 15).
    /// Everything before the restart stays lit; everything after it is
    /// ambiguous and must go dark rather than guess.
    func testTrustEndsWhereUpstreamRestartsItsNumbering() throws {
        // 2:35: labels 1...15, then a restart at 12.
        let map = try mapFor(chapter: 2, ayah: 35)
        let segments = try segmentsFor(chapter: 2, ayah: 35)
        var trustedPrefix = 0
        for index in segments.indices where map.tokenIndex(forSegmentAt: index) != nil {
            trustedPrefix = index + 1
        }
        XCTAssertEqual(trustedPrefix, 15, "the run before the restart must stay trusted")
        XCTAssertNil(map.tokenIndex(forSegmentAt: 15), "the restart itself must not be trusted")
        XCTAssertNil(map.tokenIndex(forSegmentAt: segments.count - 1), "nothing after the restart may be trusted")
    }

    /// A numbering that does not start at 1 cannot describe an ayah whose
    /// counts do not match: refuse it outright. (2:28 used to be the
    /// example here, but its counts match, so position carries it — its
    /// lying numbers are pinned by the positional test instead.)
    func testNumberingThatDoesNotStartAtOneGetsNoHighlight() {
        let map = AyahWordMap(
            text: "uno dos tres cuatro",
            segments: [[2, 0, 10], [3, 10, 20], [4, 20, 30]]
        )
        XCTAssertEqual(map.trustedSegmentCount, 0, "a numbering that starts at word 2 must be refused outright")
        XCTAssertNil(map.tokenIndex(forSegmentAt: 0))
    }

    /// A numbering that runs backwards marks the first bad entry and every
    /// entry after it as ambiguous — the words before it stay lit.
    func testANumberingThatRunsBackwardsIsDroppedFromThere() {
        let map = AyahWordMap(
            text: "uno dos tres cuatro",
            segments: [[1, 0, 10], [3, 10, 20], [2, 20, 30]]
        )
        XCTAssertEqual(map.tokenIndex(forSegmentAt: 0), 0, "word 1 lights token 0")
        XCTAssertEqual(map.tokenIndex(forSegmentAt: 1), 2, "word 3 lights token 2")
        XCTAssertNil(map.tokenIndex(forSegmentAt: 2), "the drop from 3 back to 2 ends the run")
    }

    /// 2:88 numbers word 4 twice (segments 11, words 10 — counts do not
    /// match, so this rides the numbering regime). A duplicate is not a
    /// restart: both segments light word 4 and the rest of the ayah maps
    /// in full.
    func testAnAyahThatDuplicatesItsWordNumberStillMapsFully() throws {
        let map = try mapFor(chapter: 2, ayah: 88)
        let segments = try segmentsFor(chapter: 2, ayah: 88)
        XCTAssertEqual(Int(segments[3][0]), 4)
        XCTAssertEqual(Int(segments[4][0]), 4)
        XCTAssertEqual(map.tokenIndex(forSegmentAt: 3), map.tokenIndex(forSegmentAt: 4),
                       "both segments name word 4, so both must light it")
        XCTAssertEqual(map.trustedSegmentCount, segments.count, "a duplicate must not end the run")
    }

    /// 214 ayahs open with a waqf mark, which Swift leaves as a token of
    /// its own at index 0 — the old count guard saw one extra token and
    /// went dark for the whole ayah. The mark stays unlit and word 1 maps
    /// to the token behind it.
    func testAnAyahOpeningWithAMarkStillMapsItsWords() throws {
        let map = try mapFor(chapter: 2, ayah: 26)
        let segments = try segmentsFor(chapter: 2, ayah: 26)
        XCTAssertTrue(AyahWordMap.isMark(map.tokens[0]), "2:26 must open with a decoration token for this test")
        XCTAssertEqual(map.tokenIndex(forSegmentAt: 0), 1, "word 1 lives at token 1 — token 0 is the mark")
        XCTAssertEqual(map.trustedSegmentCount, segments.count, "a leading mark must not cost the ayah its highlight")
    }

    // MARK: - Equivalence with TimingLookup

    /// `TimingLookup.wordIndex` names a word *number*; the map lights a
    /// *token*. At every instant of every segment window, the token that
    /// lights must be the token that number names — the two functions are
    /// allowed to refuse (nil) but never allowed to disagree, except where
    /// the numbers contradict the text and the map deliberately follows the
    /// text (regime 1; eight ayahs, counted below).
    func testTimingLookupAndTheWordMapNeverDisagree() throws {
        var followedTheText: [String] = []
        for chapter in try bundledChapters() {
            for (index, text) in chapter.texts.enumerated() {
                let segments = chapter.segments[index]
                let map = AyahWordMap(text: text, segments: segments)
                guard numbersAreCheckable(map, segments: segments) else {
                    followedTheText.append("\(chapter.number):\(index + 1)")
                    continue
                }
                let words = words(of: map)
                for segment in segments where segment.count == 3 {
                    let instant = (Int(segment[1]) + Int(segment[2])) / 2
                    let lit = map.activeToken(atMs: instant)
                    let named = TimingLookup.wordIndex(atMs: instant, segments: segments)
                    let location = "\(chapter.number):\(index + 1) at \(instant)ms"
                    if let lit, let named, named >= 1, named <= words.count {
                        XCTAssertEqual(
                            map.tokens[lit], words[named - 1],
                            "\(location): map lights \(map.tokens[lit]), wordIndex names \(words[named - 1])"
                        )
                    } else {
                        XCTAssertNil(lit, "\(location): lit without a nameable word")
                    }
                }
            }
        }
        XCTAssertLessThanOrEqual(
            followedTheText.count, 25,
            "too many ayahs where upstream's numbers contradict the text: \(followedTheText.sorted())"
        )
    }

    // MARK: - Fixtures

    private func chapterData(chapter: Int, ayah: Int) throws -> (text: String, segments: [[Double]]) {
        let all = try bundledChapters()
        let data = try XCTUnwrap(all.first(where: { $0.number == chapter }), "no chapter \(chapter)")
        XCTAssertTrue(data.texts.indices.contains(ayah - 1), "chapter \(chapter) has no ayah \(ayah)")
        return (data.texts[ayah - 1], data.segments[ayah - 1])
    }

    private func mapFor(chapter: Int, ayah: Int) throws -> AyahWordMap {
        let data = try chapterData(chapter: chapter, ayah: ayah)
        return AyahWordMap(text: data.text, segments: data.segments)
    }

    private func segmentsFor(chapter: Int, ayah: Int) throws -> [[Double]] {
        try chapterData(chapter: chapter, ayah: ayah).segments
    }
}
