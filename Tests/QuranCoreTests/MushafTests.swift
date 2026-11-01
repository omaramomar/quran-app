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

    /// Seventeen upstream classes collapse to seven teaching colours. This is
    /// the whole contract the legend and `Theme.tajweed(_:)` rely on.
    func testRuleGroupsCollapseEveryRule() {
        XCTAssertEqual(TajweedRule.allCases.count, 17)
        XCTAssertEqual(TajweedRule.ghunnah.group, .ghunnah)
        XCTAssertEqual(TajweedRule.idghamWithGhunnah.group, .ghunnah)
        XCTAssertEqual(TajweedRule.idghamWithoutGhunnah.group, .idgham)
        XCTAssertEqual(TajweedRule.idghamMutajanisayn.group, .idgham)
        XCTAssertEqual(TajweedRule.ikhfaShafawi.group, .ikhfa)
        XCTAssertEqual(TajweedRule.iqlab.group, .iqlab)
        XCTAssertEqual(TajweedRule.qalqalah.group, .qalqalah)
        XCTAssertEqual(TajweedRule.maddaObligatory.group, .madd)
        XCTAssertEqual(TajweedRule.maddaPermissible.group, .madd)
        XCTAssertEqual(TajweedRule.laamShamsiyah.group, .silent)
        XCTAssertEqual(TajweedRule.silent.group, .silent)
        XCTAssertEqual(Set(TajweedRule.allCases.map(\.group)), Set(TajweedGroup.allCases))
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
}
