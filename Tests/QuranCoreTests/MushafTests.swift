import XCTest
@testable import QuranCore

final class MushafTests: XCTestCase {

    // MARK: - Tajweed decoding

    func testPlainAndColouredRunsAreSplitInReadingOrder() {
        let encoded = "بِسْمِ \u{1}0\u{2}ٱ\u{3}للَّهِ"
        let segments = Tajweed.segments(from: encoded, rules: ["ham_wasl"])

        XCTAssertEqual(segments, [
            TajweedSegment(text: "بِسْمِ ", rule: nil),
            TajweedSegment(text: "ٱ", rule: .hamWasl),
            TajweedSegment(text: "للَّهِ", rule: nil),
        ])
    }

    func testEmptyInputYieldsNoSegments() {
        XCTAssertEqual(Tajweed.segments(from: "", rules: []), [])
    }

    func testUnknownRuleIndexDegradesToPlainText() {
        let segments = Tajweed.segments(from: "\u{1}9\u{2}ٱ\u{3}", rules: ["ham_wasl"])
        XCTAssertEqual(segments, [TajweedSegment(text: "ٱ", rule: nil)])
    }

    func testUnknownRuleNameDegradesToPlainText() {
        let segments = Tajweed.segments(from: "\u{1}0\u{2}ٱ\u{3}", rules: ["future_rule"])
        XCTAssertEqual(segments, [TajweedSegment(text: "ٱ", rule: nil)])
    }

    /// A file truncated mid-run still has to produce readable Quran: the
    /// markers are dropped, the letters are kept.
    func testTruncatedRunStillEmitsItsText() {
        let segments = Tajweed.segments(from: "\u{1}0\u{2}ٱ", rules: ["ham_wasl"])
        XCTAssertEqual(segments, [TajweedSegment(text: "ٱ", rule: .hamWasl)])
    }

    func testPlainRemovesEveryMarker() {
        let encoded = "text \u{1}0\u{2}more\u{3} end"
        let segments = Tajweed.segments(from: encoded, rules: ["ghunnah"])
        XCTAssertEqual(Tajweed.plain(segments), "text more end")
    }

    /// The key has eight inks and every rule either owns one or is deliberately
    /// plain. Idgham, ikhfa and iqlab carry no ink because the recitation key
    /// the reader is learning names eight colours; borrowing one of them would
    /// make the legend lie. They still decode, so re-keying is a mapping change.
    func testEveryRuleMapsToTheLegendOrIsDeliberatelyPlain() {
        XCTAssertEqual(TajweedRule.allCases.count, 18)
        XCTAssertEqual(
            Set(TajweedRule.allCases.compactMap(\.group)),
            Set(TajweedGroup.allCases)
        )
        XCTAssertEqual(TajweedGroup.allCases.count, 8)

        XCTAssertEqual(TajweedRule.ghunnah.group, .ghunnah)
        XCTAssertEqual(TajweedRule.idghamWithGhunnah.group, .ghunnah)
        XCTAssertEqual(TajweedRule.qalqalah.group, .qalqalah)
        XCTAssertEqual(TajweedRule.maddaNecessary.group, .maddNecessary)
        XCTAssertEqual(TajweedRule.maddaObligatory.group, .maddObligatory)
        XCTAssertEqual(TajweedRule.maddaPermissible.group, .maddPermissible)
        XCTAssertEqual(TajweedRule.maddaNormal.group, .maddNormal)
        XCTAssertEqual(TajweedRule.tafkhim.group, .tafkhim)
        XCTAssertEqual(TajweedRule.hamWasl.group, .silent)
        XCTAssertEqual(TajweedRule.laamShamsiyah.group, .silent)
        XCTAssertEqual(TajweedRule.silent.group, .silent)

        XCTAssertEqual(
            Set(TajweedRule.allCases.filter { $0.group == nil }),
            [
                .ikhfa, .ikhfaShafawi, .iqlab,
                .idghamWithoutGhunnah, .idghamShafawi,
                .idghamMutajanisayn, .idghamMutaqaribayn,
            ]
        )
    }

    // MARK: - Run boundaries and marks

    /// The edition's madd spans start at the vowel, not at the letter: the
    /// span of 1:1 is kasra + ya, and the kasra belongs to the preceding ha.
    /// A mark that opens a run has no base of its own.
    func testLeadingKasraMovesBackToTheLetterBeforeTheMadd() {
        let encoded = "رَّح\u{1}0\u{2}ِي\u{3}مِ"
        let segments = Tajweed.segments(from: encoded, rules: ["madda_permissible"])

        XCTAssertEqual(segments, [
            TajweedSegment(text: "رَّح" + "\u{0650}", rule: nil),
            TajweedSegment(text: "ي", rule: .maddaPermissible),
            TajweedSegment(text: "مِ", rule: nil),
        ])
        XCTAssertEqual(Tajweed.plain(segments), "رَّح" + "\u{0650}" + "يمِ")
    }

    /// Some madd spans begin with the fatha of the letter before a Quranic
    /// alef (U+0672 in the edition's orthography).
    func testLeadingFathaMovesBackBeforeTheQuranicAlef() {
        let encoded = "صِر\u{1}0\u{2}َٲ\u{3}طَ"
        let segments = Tajweed.segments(from: encoded, rules: ["madda_normal"])

        XCTAssertEqual(segments, [
            TajweedSegment(text: "صِر" + "\u{064E}", rule: nil),
            TajweedSegment(text: "ٲ", rule: .maddaNormal),
            TajweedSegment(text: "طَ", rule: nil),
        ])
        XCTAssertEqual(Tajweed.plain(segments), "صِر" + "\u{064E}" + "ٲطَ")
    }

    /// A run that is nothing but a mark is fully absorbed by its letter, and
    /// the run disappears instead of leaving an empty coloured segment.
    func testMarkOnlyRunIsAbsorbedByItsLetter() {
        let encoded = "ب\u{1}0\u{2}ِ\u{3}"
        let segments = Tajweed.segments(from: encoded, rules: ["ghunnah"])

        XCTAssertEqual(segments, [TajweedSegment(text: "بِ", rule: nil)])
    }

    /// The whole bismillah: no run may open on a mark, and normalising the
    /// boundaries must not add, drop, or reorder a single character.
    func testAlFatihahRunsStartOnLettersAndKeepTheText() {
        let encoded = "بِسْمِ \u{1}0\u{2}ٱ\u{3}للَّهِ \u{1}0\u{2}ٱ\u{3}\u{1}1\u{2}ل\u{3}رَّحْمَ\u{1}2\u{2}ـٰ\u{3}نِ \u{1}0\u{2}ٱ\u{3}\u{1}1\u{2}ل\u{3}رَّح\u{1}3\u{2}ِي\u{3}مِ"
        let rules = ["ham_wasl", "laam_shamsiyah", "madda_normal", "madda_permissible"]
        let segments = Tajweed.segments(from: encoded, rules: rules)

        for segment in segments {
            guard let first = segment.text.first else { continue }
            XCTAssertFalse(
                first.unicodeScalars.allSatisfy({ scalar in
                    switch scalar.properties.generalCategory {
                    case .nonspacingMark, .enclosingMark: return true
                    default: return false
                    }
                }),
                "run starts on a mark with no base: \(segment)"
            )
        }

        XCTAssertEqual(
            Tajweed.plain(segments),
            "بِسْمِ ٱللَّهِ ٱلرَّحْمَـٰنِ ٱلرَّحِيمِ"
        )
        XCTAssertEqual(
            segments.first { $0.rule == .maddaPermissible }?.text,
            "ي"
        )
    }

    // MARK: - Derived tafkhim

    /// The edition marks sounds, not letters, so tafkhim is the one rule the
    /// app derives: the seven isti'la letters are cut out of plain runs only.
    func testTafkhimSplitsHeavyLettersOutOfPlainText() {
        let segments = [
            TajweedSegment(text: "قُلْ ", rule: nil),
            TajweedSegment(text: "ٱ", rule: .hamWasl),
            TajweedSegment(text: "للَّهُ", rule: nil),
        ]

        XCTAssertEqual(Tajweed.applyingTafkhim(to: segments), [
            // The letter travels with its harakah; the rest of the run stays
            // plain so no ayah is repainted wholesale.
            TajweedSegment(text: "قُ", rule: .tafkhim),
            TajweedSegment(text: "لْ ", rule: nil),
            TajweedSegment(text: "ٱ", rule: .hamWasl),
            TajweedSegment(text: "للَّهُ", rule: nil),
        ])
    }

    /// A heavy letter inside an existing run keeps that run's ink: qalqalah is
    /// the more specific instruction and must not be replaced by tafkhim.
    func testTafkhimDoesNotReachInsideRuleRuns() {
        let segments = [
            TajweedSegment(text: "يُقَ", rule: nil),
            TajweedSegment(text: "طْ", rule: .qalqalah),
        ]

        XCTAssertEqual(Tajweed.applyingTafkhim(to: segments), [
            TajweedSegment(text: "يُ", rule: nil),
            TajweedSegment(text: "قَ", rule: .tafkhim),
            TajweedSegment(text: "طْ", rule: .qalqalah),
        ])
    }

    /// A harakah is part of the same grapheme as the letter, so "قَ" has to
    /// match as qaf — the scalar check must not require a bare consonant.
    func testTafkhimMatchesLetterWhenCarryingAHarakah() {
        let segments = [TajweedSegment(text: "قَ", rule: nil)]
        XCTAssertEqual(
            Tajweed.applyingTafkhim(to: segments),
            [TajweedSegment(text: "قَ", rule: .tafkhim)]
        )
    }

    func testTafkhimLeavesPlainTextWithNoHeavyLetterWhole() {
        let segments = [TajweedSegment(text: "بِسْمِ ٱللَّهِ", rule: nil)]
        XCTAssertEqual(Tajweed.applyingTafkhim(to: segments), segments)
    }

    /// Colour must never change a letter: the page after tafkhim is the same
    /// Quran as the page before it.
    func testTafkhimPreservesThePlainText() {
        let encoded = "قُلْ \u{1}0\u{2}ٱ\u{3}للَّهُ صَمَدٌ"
        let segments = Tajweed.segments(from: encoded, rules: ["ham_wasl"])
        let decorated = Tajweed.applyingTafkhim(to: segments)

        XCTAssertEqual(Tajweed.plain(decorated), Tajweed.plain(segments))
        XCTAssertTrue(decorated.contains { $0.rule == .tafkhim })
    }

    // MARK: - Arabic numerals

    func testArabicNumeralsCoverZeroThroughMushafLength() {
        XCTAssertEqual(ArabicNumerals.string(0), "٠")
        XCTAssertEqual(ArabicNumerals.string(7), "٧")
        XCTAssertEqual(ArabicNumerals.string(10), "١٠")
        XCTAssertEqual(ArabicNumerals.string(114), "١١٤")
        XCTAssertEqual(ArabicNumerals.string(286), "٢٨٦")
    }

    func testNegativeInputRendersItsMagnitude() {
        XCTAssertEqual(ArabicNumerals.string(-5), "٥")
    }

    // MARK: - Settings migration

    /// A settings file written before the Mushaf existed must not be thrown
    /// away. `SettingsStore.load` falls back to defaults on *any* decode
    /// failure, so a missing Mushaf key would silently reset the reciter, the
    /// khatma goal, and every favourite.
    func testSettingsDecodeFromPreMushafFile() throws {
        let legacy = """
        {
          "reciterID": 4,
          "rate": 1.25,
          "repeatMode": "chapter",
          "textSize": 30,
          "resumeChapter": 67,
          "resumeMs": 45000,
          "favoriteReciterIDs": [2, 9]
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let settings = try decoder.decode(Settings.self, from: Data(legacy.utf8))

        XCTAssertEqual(settings.reciterID, 4)
        XCTAssertEqual(settings.rate, 1.25)
        XCTAssertEqual(settings.repeatMode, .chapter)
        XCTAssertEqual(settings.textSize, 30)
        XCTAssertEqual(settings.resumeChapter, 67)
        XCTAssertEqual(settings.resumeMs, 45_000)
        XCTAssertEqual(settings.favoriteReciterIDs, [2, 9])

        XCTAssertEqual(settings.mushafTextSize, SettingsStore.defaultMushafTextSize)
        XCTAssertTrue(settings.mushafTajweed)
        XCTAssertFalse(settings.mushafTranslation)
        XCTAssertEqual(settings.mushafChapter, 1)
        XCTAssertEqual(settings.mushafAyah, 1)
        XCTAssertFalse(settings.hasOpenedMushaf)
    }

    func testMushafSettingsRoundTrip() throws {
        var settings = SettingsStore.default
        settings.mushafTextSize = 42
        settings.mushafTajweed = false
        settings.mushafTranslation = true
        settings.mushafChapter = 18
        settings.mushafAyah = 10
        settings.hasOpenedMushaf = true

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }

    func testSanitizeClampsMushafSizeAndRepairsPosition() {
        var settings = SettingsStore.default
        settings.mushafTextSize = 200
        settings.mushafChapter = 999
        settings.mushafAyah = -3

        let repaired = SettingsStore.sanitized(
            settings,
            reciterIDs: [2, 9],
            chapterIDs: [1, 2, 3]
        )

        XCTAssertEqual(repaired.mushafTextSize, SettingsStore.maximumMushafTextSize)
        XCTAssertEqual(repaired.mushafChapter, 1)
        XCTAssertEqual(repaired.mushafAyah, 1)
    }

    func testSanitizeClampsBelowMinimum() {
        var settings = SettingsStore.default
        settings.mushafTextSize = 1

        let repaired = SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1])
        XCTAssertEqual(repaired.mushafTextSize, SettingsStore.minimumMushafTextSize)
    }

    // MARK: - Qalqalah spelling

    /// The bundled edition names the class `qalaqah`. The enum used to spell
    /// it `qalqalah`, so the raw value never matched and every qalqalah run
    /// decoded to plain text — the key's turquoise ink was never drawn.
    func testQalqalahDecodesTheBundledEditionsSpelling() {
        XCTAssertEqual(TajweedRule(rawValue: "qalaqah"), .qalqalah)
        XCTAssertEqual(TajweedRule.allCases.count, 18)

        let segments = Tajweed.segments(
            from: "\u{1}0\u{2}ق\u{3}",
            rules: ["qalaqah"]
        )
        XCTAssertEqual(segments, [TajweedSegment(text: "ق", rule: .qalqalah)])
        XCTAssertEqual(segments.first?.rule?.group, .qalqalah)
    }

    // MARK: - Page slicing

    /// A page ends where the next line would start. Every line has to appear
    /// exactly once and in order, or the surah repeats or loses a line at the
    /// seam between two pages.
    func testPagesCoverEveryLineOnceAndKeepOrder() {
        let tops = (0..<40).map { Double($0) * 60 }
        let pages = MushafPagination.pages(lineTops: tops, totalHeight: 40 * 60, maxHeight: 300)

        XCTAssertFalse(pages.isEmpty)
        XCTAssertEqual(pages.first?.lowerBound, 0)
        XCTAssertEqual(pages.last?.upperBound, tops.count)
        for (page, next) in zip(pages, pages.dropFirst()) {
            XCTAssertEqual(page.upperBound, next.lowerBound)
        }
        for page in pages {
            XCTAssertFalse(page.isEmpty)
        }
    }

    /// A 300pt page holds five 60pt lines: the sixth line would start at 300
    /// and its box would end past the page.
    func testPageHeightIsTheNextLinesTop() {
        let tops = (0..<20).map { Double($0) * 60 }
        let pages = MushafPagination.pages(lineTops: tops, totalHeight: 20 * 60, maxHeight: 300)

        XCTAssertEqual(pages.first, 0..<5)
        XCTAssertEqual(pages.first.map { Double($0.count) * 60 }, 300)
    }

    /// The last page ends at the paragraph's bottom, not at the first line of
    /// a page that does not exist, so the final descender is not clipped.
    func testLastPageUsesTheParagraphHeight() {
        let tops = [0, 60, 120].map(Double.init)
        let pages = MushafPagination.pages(lineTops: tops, totalHeight: 200, maxHeight: 300)

        XCTAssertEqual(pages, [0..<3])
        XCTAssertEqual(pages.last.map { 200 - tops[$0.lowerBound] }, 200)
    }

    /// A single line taller than the page still gets a page of its own; a
    /// reader can never be handed an empty range.
    func testLineTallerThanAPageStillGetsItsOwnPage() {
        let tops = [0, 400, 800].map(Double.init)
        let pages = MushafPagination.pages(lineTops: tops, totalHeight: 1200, maxHeight: 100)

        XCTAssertEqual(pages, [0..<1, 1..<2, 2..<3])
    }

    func testNoLinesYieldsNoPages() {
        XCTAssertEqual(MushafPagination.pages(lineTops: [], totalHeight: 0, maxHeight: 300), [])
        XCTAssertEqual(
            MushafPagination.pages(lineTops: [0, 10], totalHeight: 20, maxHeight: 0),
            []
        )
    }

    // MARK: - Whole-bundle text integrity

    private func bundledData() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/QuranCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
            .appendingPathComponent("Resources").appendingPathComponent("QuranData")
    }

    /// Every ayah of the tajweed edition must decode back to that edition's
    /// own text, character for character, once the colour markup is removed.
    ///
    /// The decoder moves an opening vowel back onto the letter before it so a
    /// colour run never starts on a bare mark. That move is *between segments*,
    /// never inside a verse — this is the test that proves the normalization
    /// cannot add, drop, reorder, or respell a single Quranic character across
    /// the whole 6,236-verse bundle.
    ///
    /// The oracle is `tajweed.json`, not `ayahs.json`. Those are two different
    /// canonical editions: `uthmani_tajweed` writes a sukun where `uthmani`
    /// writes a small rounded zero, keeps a ZWNJ before a waqf mark where the
    /// plain text has a space, and uses different superscript-alef forms
    /// (U+0670 / U+0672 / U+06E2). Comparing across editions reports about
    /// 4,200 false differences and says nothing about this decoder.
    func testEveryVerseDecodesBackToItsEditionsOwnText() throws {
        let directory = bundledData()
        let data = try Data(contentsOf: directory.appendingPathComponent("tajweed.json"))
        let file = try JSONDecoder().decode(TajweedFile.self, from: data)

        var verses = 0
        for (chapter, encodedVerses) in file.chapters {
            for (index, encoded) in encodedVerses.enumerated() {
                let segments = Tajweed.applyingTafkhim(
                    to: Tajweed.segments(from: encoded, rules: file.rules)
                )
                XCTAssertEqual(
                    segments.map(\.text).joined(),
                    Self.strippingMarkup(encoded),
                    "surah \(chapter) ayah \(index + 1) changed"
                )
                verses += 1
            }
        }
        XCTAssertEqual(verses, 6236)
    }

    /// The text the decoder emits must contain no colour markers at all: a
    /// stray `\u{1}`–`\u{3}` would be drawn as a missing glyph on the page.
    func testNoDecodedTextCarriesAColourMarker() throws {
        let loader = try QuranBundleLoader(directory: bundledData())
        for chapter in loader.chapterIDs {
            guard let edition = loader.tajweed(chapter: chapter) else { continue }
            for (index, segments) in edition.enumerated() {
                for segment in segments {
                    XCTAssertNil(
                        segment.text.unicodeScalars.first {
                            (0x01...0x03).contains($0.value)
                        },
                        "surah \(chapter) ayah \(index + 1) kept a marker"
                    )
                }
            }
        }
    }

    /// A minimal, independent reader of the edition's markup: `\u{1}` opens a
    /// rule, `\u{2}` closes its index, `\u{3}` ends the run. Characters inside
    /// the rule header are indices, not text.
    private static func strippingMarkup(_ encoded: String) -> String {
        var out = ""
        var inHeader = false
        for character in encoded {
            switch character {
            case "\u{1}":
                inHeader = true
            case "\u{2}":
                inHeader = false
            case "\u{3}":
                break
            default:
                if !inHeader { out.append(character) }
            }
        }
        return out
    }

    private struct TajweedFile: Decodable {
        let rules: [String]
        let chapters: [String: [String]]
    }

    /// No decoded run may begin with a combining mark.
    ///
    /// A run that starts on a mark has no base in its own shaping context; when
    /// that run was also a colour run, CoreText drew the mark on a dotted
    /// circle and the tashkeel detached from the letters. The decoder's
    /// boundary move is what prevents it, and it has to hold for the real
    /// edition, not just the fixtures.
    func testNoDecodedRunStartsOnAnAttachingMark() throws {
        let loader = try QuranBundleLoader(directory: bundledData())
        var checked = 0

        for chapter in loader.chapterIDs {
            guard let edition = loader.tajweed(chapter: chapter) else { continue }
            for (index, segments) in edition.enumerated() {
                for segment in segments {
                    guard let first = segment.text.unicodeScalars.first else {
                        XCTFail("surah \(chapter) ayah \(index + 1) has an empty run")
                        continue
                    }
                    XCTAssertFalse(
                        Self.isAttaching(first),
                        "surah \(chapter) ayah \(index + 1) starts a run on \(first)"
                    )
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 40_000)
    }

    private static func isAttaching(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark:
            return true
        default:
            return scalar == "\u{200C}" || scalar == "\u{200D}"
        }
    }

    // MARK: - Dagger-alef alias

    /// The page must never hand U+0672 to CoreText.
    ///
    /// The bundled face maps that character to a 0.7 em ornamental ring, not to
    /// the dagger alef the Mushaf prints, so drawing it as-is puts a large
    /// empty circle inside words such as `ذَٰلِكَ` and `ٱلصَّلَوٰةَ` — yellow
    /// when the word sits in a madda run. The face's real dagger alef is
    /// U+0670, which is also how the same publisher's plain Uthmani text spells
    /// these words, so the page rewrites the alias one for one.
    ///
    /// This test pins that rewrite over all 114 chapters: every U+0672 is gone,
    /// the scalar count is unchanged, and every scalar is either the same one or
    /// the dagger alef that replaced it.
    func testDaggerAlefAliasRewritesOnlyU0672() throws {
        let directory = bundledData()
        let data = try Data(contentsOf: directory.appendingPathComponent("tajweed.json"))
        let file = try JSONDecoder().decode(TajweedFile.self, from: data)

        var rewritten = 0
        for (chapter, verses) in file.chapters {
            for (index, encoded) in verses.enumerated() {
                let text = Self.strippingMarkup(encoded)
                let presented = MushafOrthography.presentingDaggerAlefs(text)
                rewritten += text.unicodeScalars.filter { $0 == "\u{0672}" }.count

                XCTAssertFalse(
                    presented.unicodeScalars.contains("\u{0672}"),
                    "surah \(chapter) ayah \(index + 1) still hands U+0672 to CoreText"
                )
                XCTAssertEqual(
                    presented.unicodeScalars.count,
                    text.unicodeScalars.count,
                    "surah \(chapter) ayah \(index + 1) changed length"
                )
                for (before, after) in zip(text.unicodeScalars, presented.unicodeScalars) {
                    let expected: Unicode.Scalar = before == "\u{0672}" ? "\u{0670}" : before
                    XCTAssertEqual(
                        after,
                        expected,
                        "surah \(chapter) ayah \(index + 1) changed a character"
                    )
                }
            }
        }
        XCTAssertEqual(rewritten, 1_561)

        // One UTF-16 unit in, one out: the ink array is built per unit, so a
        // length change would shift every colour after the first dagger alef.
        let sample = "ذَٰلِكَ ٱلْكِتَـٰبُ"
        XCTAssertEqual(
            MushafOrthography.presentingDaggerAlefs(sample).utf16.count,
            sample.utf16.count
        )

        // The word that showed the ring in the mirror render, 2:2.
        let chapterTwo = file.chapters["2"] ?? []
        XCTAssertTrue(chapterTwo.count > 1)
        let second = MushafOrthography.presentingDaggerAlefs(Self.strippingMarkup(chapterTwo[1]))
        XCTAssertTrue(second.contains("ذَٰلِكَ"), "2:2 lost its dagger alef")
        XCTAssertFalse(second.unicodeScalars.contains("\u{0672}"))
    }

    /// The rewrite must agree with the same publisher's plain Uthmani text.
    ///
    /// `uthmani_tajweed` and `uthmani` are different editions, but they print
    /// the same dagger alefs: verse by verse across all 6,236 ayahs, the count
    /// of U+0670 + U+0672 in the tajweed edition equals the count of U+0670 in
    /// the plain one. That is the evidence the alias is a respelling of the
    /// same mark rather than a change to the text — and it catches a rewrite
    /// that dropped, doubled, or skipped a character. The UTF-16 length must
    /// also be unchanged, or the per-unit ink array would shift.
    func testDaggerAlefsMatchThePlainEditionVerseByVerse() throws {
        let directory = bundledData()
        let tajweed = try JSONDecoder().decode(
            TajweedFile.self,
            from: try Data(contentsOf: directory.appendingPathComponent("tajweed.json"))
        )
        let plain = try JSONDecoder().decode(
            [String: [String]].self,
            from: try Data(contentsOf: directory.appendingPathComponent("ayahs.json"))
        )

        func daggerAlefs(_ text: String) -> Int {
            text.unicodeScalars.reduce(0) { count, scalar in
                let isDagger = scalar == "\u{0670}" || scalar == "\u{0672}"
                return count + (isDagger ? 1 : 0)
            }
        }

        var verses = 0
        for (chapter, encodedVerses) in tajweed.chapters {
            let plainVerses = try XCTUnwrap(
                plain[chapter],
                "surah \(chapter) missing from ayahs.json"
            )
            XCTAssertEqual(
                plainVerses.count,
                encodedVerses.count,
                "surah \(chapter) verse count differs between editions"
            )
            for (index, encoded) in encodedVerses.enumerated() {
                let text = Self.strippingMarkup(encoded)
                let presented = MushafOrthography.presentingDaggerAlefs(text)
                XCTAssertEqual(
                    presented.utf16.count,
                    text.utf16.count,
                    "surah \(chapter) ayah \(index + 1) changed UTF-16 length"
                )
                XCTAssertEqual(
                    daggerAlefs(text),
                    daggerAlefs(plainVerses[index]),
                    "surah \(chapter) ayah \(index + 1) dagger-alef count differs from the plain edition"
                )
                verses += 1
            }
        }
        XCTAssertEqual(verses, 6236)
    }

    // MARK: - Small-high-zero alias

    /// The page must never hand U+06DF to CoreText either.
    ///
    /// The tajweed edition writes U+06DF (ARABIC SMALL HIGH ROUNDED ZERO) in 66
    /// places. The bundled HAFS face implements the same recitation sign as
    /// U+06E0 (ARABIC SMALL HIGH UPRIGHT RECTANGULAR ZERO); U+06DF is a second
    /// code point mapped to the same 0.7 em placeholder outline as U+0672, so
    /// drawing it as written puts a ring above the letter instead of a zero.
    /// This test pins the rewrite over all 114 chapters: every U+06DF is gone,
    /// the scalar count is unchanged, and every scalar is either the same one
    /// or the upright zero that replaced it.
    func testSmallHighZeroAliasRewritesOnlyU06DF() throws {
        let directory = bundledData()
        let data = try Data(contentsOf: directory.appendingPathComponent("tajweed.json"))
        let file = try JSONDecoder().decode(TajweedFile.self, from: data)

        var rewritten = 0
        for (chapter, verses) in file.chapters {
            for (index, encoded) in verses.enumerated() {
                let text = Self.strippingMarkup(encoded)
                let presented = MushafOrthography.presentingSmallHighZero(text)
                rewritten += text.unicodeScalars.filter { $0 == "\u{06DF}" }.count

                XCTAssertFalse(
                    presented.unicodeScalars.contains("\u{06DF}"),
                    "surah \(chapter) ayah \(index + 1) still hands U+06DF to CoreText"
                )
                XCTAssertEqual(
                    presented.unicodeScalars.count,
                    text.unicodeScalars.count,
                    "surah \(chapter) ayah \(index + 1) changed length"
                )
                for (before, after) in zip(text.unicodeScalars, presented.unicodeScalars) {
                    let expected: Unicode.Scalar = before == "\u{06DF}" ? "\u{06E0}" : before
                    XCTAssertEqual(
                        after,
                        expected,
                        "surah \(chapter) ayah \(index + 1) changed a character"
                    )
                }
            }
        }
        XCTAssertEqual(rewritten, 66)

        // One UTF-16 unit in, one out: the ink array is built per unit.
        let sample = "عَلِيمًا حَكِيمًا ۠"
        XCTAssertEqual(
            MushafOrthography.presentingSmallHighZero(sample).utf16.count,
            sample.utf16.count
        )
    }

    /// The rewrite must agree with the same publisher's plain Uthmani text.
    ///
    /// Where the tajweed edition spells the sign U+06DF, the plain edition
    /// spells it U+06E0. Verse by verse across all 6,236 ayahs the two counts
    /// agree, which is the evidence that this is a respelling of one recitation
    /// sign and not a change to the text — and it catches a rewrite that
    /// dropped, doubled, or skipped a character.
    func testSmallHighZeroMatchesThePlainEditionVerseByVerse() throws {
        let directory = bundledData()
        let tajweed = try JSONDecoder().decode(
            TajweedFile.self,
            from: try Data(contentsOf: directory.appendingPathComponent("tajweed.json"))
        )
        let plain = try JSONDecoder().decode(
            [String: [String]].self,
            from: try Data(contentsOf: directory.appendingPathComponent("ayahs.json"))
        )

        var verses = 0
        for (chapter, encodedVerses) in tajweed.chapters {
            let plainVerses = try XCTUnwrap(
                plain[chapter],
                "surah \(chapter) missing from ayahs.json"
            )
            XCTAssertEqual(
                plainVerses.count,
                encodedVerses.count,
                "surah \(chapter) verse count differs between editions"
            )
            for (index, encoded) in encodedVerses.enumerated() {
                let text = Self.strippingMarkup(encoded)
                let presented = MushafOrthography.presentingSmallHighZero(text)
                XCTAssertEqual(
                    presented.utf16.count,
                    text.utf16.count,
                    "surah \(chapter) ayah \(index + 1) changed UTF-16 length"
                )
                let rounded = text.unicodeScalars.filter { $0 == "\u{06DF}" }.count
                let upright = plainVerses[index].unicodeScalars.filter { $0 == "\u{06E0}" }.count
                XCTAssertEqual(
                    rounded,
                    upright,
                    "surah \(chapter) ayah \(index + 1) small-high-zero count differs from the plain edition"
                )
                verses += 1
            }
        }
        XCTAssertEqual(verses, 6236)
    }

    // MARK: - Rare-mark aliases

    /// The two marks this edition uses once each must reach the face as marks
    /// it draws, not as its placeholder outline.
    ///
    /// `uthmani_tajweed` writes U+06E3 (SMALL LOW SEEN) only in 52:37 and
    /// U+06EB (EMPTY CENTRE HIGH STOP) only in 12:11. The bundled face maps
    /// both to a placeholder, while the publisher's QPC Hafs text spells those
    /// exact words U+06DC (SMALL HIGH SEEN) and U+06EC (ROUNDED HIGH STOP WITH
    /// FILLED CENTRE). The page presents the same sign with the publisher's
    /// code point. This test pins the counts and both verses, and checks that
    /// nothing else in the 6,236 ayahs changed.
    func testRareMarkAliasesRewriteOnlyTheirOwnCodePoints() throws {
        let directory = bundledData()
        let data = try Data(contentsOf: directory.appendingPathComponent("tajweed.json"))
        let file = try JSONDecoder().decode(TajweedFile.self, from: data)

        var seenRewrites = 0
        var stopRewrites = 0
        for (chapter, verses) in file.chapters {
            for (index, encoded) in verses.enumerated() {
                let text = Self.strippingMarkup(encoded)
                let presented = MushafOrthography.presentingHighStop(
                    MushafOrthography.presentingSmallSeen(text)
                )
                seenRewrites += text.unicodeScalars.filter { $0 == "\u{06E3}" }.count
                stopRewrites += text.unicodeScalars.filter { $0 == "\u{06EB}" }.count

                XCTAssertFalse(
                    presented.unicodeScalars.contains("\u{06E3}"),
                    "surah \(chapter) ayah \(index + 1) still hands U+06E3 to CoreText"
                )
                XCTAssertFalse(
                    presented.unicodeScalars.contains("\u{06EB}"),
                    "surah \(chapter) ayah \(index + 1) still hands U+06EB to CoreText"
                )
                XCTAssertEqual(
                    presented.unicodeScalars.count,
                    text.unicodeScalars.count,
                    "surah \(chapter) ayah \(index + 1) changed length"
                )
                XCTAssertEqual(
                    presented.utf16.count,
                    text.utf16.count,
                    "surah \(chapter) ayah \(index + 1) changed UTF-16 length"
                )
                for (before, after) in zip(text.unicodeScalars, presented.unicodeScalars) {
                    let expected: Unicode.Scalar
                    if before == "\u{06E3}" {
                        expected = "\u{06DC}"
                    } else if before == "\u{06EB}" {
                        expected = "\u{06EC}"
                    } else {
                        expected = before
                    }
                    XCTAssertEqual(
                        after,
                        expected,
                        "surah \(chapter) ayah \(index + 1) changed a character"
                    )
                }
            }
        }
        XCTAssertEqual(seenRewrites, 1)
        XCTAssertEqual(stopRewrites, 1)

        let chapter52 = file.chapters["52"] ?? []
        let chapter12 = file.chapters["12"] ?? []
        XCTAssertTrue(chapter52.count >= 37)
        XCTAssertTrue(chapter12.count >= 11)

        let musaytirun = MushafOrthography.presentingSupportedMarks(
            Self.strippingMarkup(chapter52[36])
        )
        XCTAssertTrue(musaytirun.unicodeScalars.contains("\u{06DC}"), "52:37 lost its small seen")
        XCTAssertFalse(musaytirun.unicodeScalars.contains("\u{06E3}"))

        let tamanna = MushafOrthography.presentingSupportedMarks(
            Self.strippingMarkup(chapter12[10])
        )
        XCTAssertTrue(tamanna.unicodeScalars.contains("\u{06EC}"), "12:11 lost its high stop")
        XCTAssertFalse(tamanna.unicodeScalars.contains("\u{06EB}"))
    }
}
