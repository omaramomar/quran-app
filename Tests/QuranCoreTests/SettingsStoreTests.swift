import XCTest
@testable import QuranCore

final class SettingsStoreTests: XCTestCase {

    private var fileURL: URL!

    override func setUpWithError() throws {
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-\(UUID().uuidString).json")
    }

    override func tearDownWithError() throws {
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        var parts = DateComponents()
        parts.year = year; parts.month = month; parts.day = day; parts.hour = hour
        return Calendar(identifier: .gregorian).date(from: parts)!
    }

    // MARK: defaults

    func testDefaultsAreSane() {
        let settings = SettingsStore.default
        XCTAssertEqual(settings.rate, 1.0)
        XCTAssertEqual(settings.repeatMode, .off)
        XCTAssertEqual(settings.textSize, SettingsStore.defaultTextSize)
        XCTAssertNil(settings.sleepMinutes)
        XCTAssertNil(settings.sleepDeadline)
        XCTAssertGreaterThanOrEqual(settings.resumeChapter, 1)
        XCTAssertGreaterThanOrEqual(settings.resumeMs, 0)
        // 0 means "not chosen yet"; the app resolves it against the reciters
        // actually present in the bundle.
        XCTAssertEqual(settings.reciterID, 0)
    }

    // MARK: persistence

    func testSaveThenLoadRoundTrips() throws {
        var settings = SettingsStore.default
        settings.reciterID = 4
        settings.rate = 1.25
        settings.repeatMode = .chapter
        settings.textSize = 32
        settings.resumeChapter = 67
        settings.resumeMs = 45_000
        settings.sleepMinutes = 30
        settings.sleepDeadline = date(2026, 9, 25, 18)

        try SettingsStore.save(settings, to: fileURL)
        XCTAssertEqual(SettingsStore.load(from: fileURL), settings)
    }

    func testMissingFileLoadsDefaultsInsteadOfThrowing() throws {
        XCTAssertEqual(SettingsStore.load(from: fileURL), SettingsStore.default)
    }

    func testCorruptFileLoadsDefaultsInsteadOfThrowing() throws {
        try "{not json at all".data(using: .utf8)!.write(to: fileURL)
        XCTAssertEqual(SettingsStore.load(from: fileURL), SettingsStore.default)
    }

    func testSaveCreatesMissingIntermediateDirectories() throws {
        let nested = fileURL
            .appendingPathComponent("a", isDirectory: true)
            .appendingPathComponent("settings.json")
        try SettingsStore.save(SettingsStore.default, to: nested)
        XCTAssertTrue(FileManager.default.fileExists(atPath: nested.path))
        try? FileManager.default.removeItem(at: nested.deletingLastPathComponent())
    }

    // MARK: sanitising against what the bundle actually contains

    func testUnknownReciterFallsBackToTheFirstAvailable() {
        var settings = SettingsStore.default
        // Reciter 8 was dropped from the bundle because it 404s upstream; a
        // stored id for it must not leave the app with no audio source.
        settings.reciterID = 8
        let resolved = SettingsStore.sanitized(settings, reciterIDs: [2, 1, 3], chapterIDs: [1, 2])
        XCTAssertEqual(resolved.reciterID, 2)

        settings.reciterID = 0
        XCTAssertEqual(
            SettingsStore.sanitized(settings, reciterIDs: [2, 1, 3], chapterIDs: [1, 2]).reciterID,
            2
        )
        // No reciters at all: leave it alone rather than invent an id.
        XCTAssertEqual(
            SettingsStore.sanitized(settings, reciterIDs: [], chapterIDs: []).reciterID, 0
        )
    }

    func testUnknownRateClampsToTheNearestAllowedOne() {
        var settings = SettingsStore.default
        settings.rate = 3.0
        XCTAssertEqual(SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).rate, 1.5)
        settings.rate = 0.1
        XCTAssertEqual(SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).rate, 0.75)
        settings.rate = 1.13
        XCTAssertEqual(SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).rate, 1.25)
        settings.rate = 0
        XCTAssertEqual(SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).rate, 0.75)
    }

    func testResumePositionIsClampedToSomethingReal() {
        var settings = SettingsStore.default
        settings.resumeChapter = 999
        settings.resumeMs = -5000
        let resolved = SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1, 67])
        XCTAssertEqual(resolved.resumeChapter, 1)
        XCTAssertEqual(resolved.resumeMs, 0)

        settings.resumeChapter = 67
        settings.resumeMs = 12_000
        XCTAssertEqual(
            SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1, 67]).resumeChapter,
            67
        )
    }

    func testExpiredSleepTimerIsClearedOnLoad() {
        var settings = SettingsStore.default
        settings.sleepMinutes = 30
        settings.sleepDeadline = Date(timeIntervalSinceNow: -3600)
        let resolved = SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1])
        XCTAssertNil(resolved.sleepDeadline)
        XCTAssertNil(resolved.sleepMinutes)

        settings.sleepDeadline = Date(timeIntervalSinceNow: 3600)
        let live = SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1])
        XCTAssertEqual(live.sleepMinutes, 30)
    }

    func testNonPositiveSleepDurationIsTreatedAsOff() {
        var settings = SettingsStore.default
        settings.sleepMinutes = 0
        let resolved = SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1])
        XCTAssertNil(resolved.sleepMinutes)
    }

    func testTextSizeStaysInsideTheReadableRange() {
        var settings = SettingsStore.default
        settings.textSize = 4
        XCTAssertEqual(
            SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).textSize,
            SettingsStore.minimumTextSize
        )
        settings.textSize = 400
        XCTAssertEqual(
            SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).textSize,
            SettingsStore.maximumTextSize
        )
    }

    // MARK: playback rules

    func testRatesAreExactlyTheFourSpecified() {
        XCTAssertEqual(PlaybackRules.rates, [0.75, 1.0, 1.25, 1.5])
        XCTAssertEqual(PlaybackRules.sanitized(rate: 1.0), 1.0)
        XCTAssertTrue(PlaybackRules.rates.contains(PlaybackRules.sanitized(rate: 2.7)))
    }

    /// Home's chips and Now Playing's menu both read this list, so it is the
    /// single place the advertised spans can be wrong. Ascending, positive,
    /// and exactly the five spec 3.4 values.
    func testSleepDurationsAreExactlyTheFiveSpecifiedSpans() {
        XCTAssertEqual(PlaybackRules.sleepDurations.map(\.minutes), [30, 60, 180, 300, 480])
        XCTAssertEqual(PlaybackRules.sleepDurations.map(\.label), ["30m", "1h", "3h", "5h", "8h"])
        XCTAssertEqual(Set(PlaybackRules.sleepDurations.map(\.id)).count,
                       PlaybackRules.sleepDurations.count)
    }

    func testChapterOrderingWrapsAroundTheMushaf() {
        let ids = Array(1...114)
        XCTAssertEqual(PlaybackRules.nextChapter(after: 114, chapterIDs: ids), 1)
        XCTAssertEqual(PlaybackRules.nextChapter(after: 1, chapterIDs: ids), 2)
        XCTAssertEqual(PlaybackRules.previousChapter(before: 1, chapterIDs: ids), 114)
        XCTAssertEqual(PlaybackRules.previousChapter(before: 114, chapterIDs: ids), 113)
        // An id that is not in the list must still produce a usable answer.
        XCTAssertEqual(PlaybackRules.nextChapter(after: 999, chapterIDs: ids), 1)
        XCTAssertEqual(PlaybackRules.nextChapter(after: 1, chapterIDs: []), 1)
    }

    func testRepeatModeSurvivesANameChange() {
        XCTAssertEqual(RepeatMode.off.rawValue, "off")
        XCTAssertEqual(RepeatMode.chapter.rawValue, "chapter")
        XCTAssertEqual(RepeatMode.allCases.count, 2)
    }

    // MARK: favorites

    func testFavoritesDefaultToEmpty() {
        XCTAssertTrue(SettingsStore.default.favoriteReciterIDs.isEmpty)
    }

    func testSaveThenLoadPreservesFavorites() throws {
        var settings = SettingsStore.default
        settings.favoriteReciterIDs = [3, 1, 12]
        try SettingsStore.save(settings, to: fileURL)
        XCTAssertEqual(SettingsStore.load(from: fileURL).favoriteReciterIDs, [3, 1, 12])
    }

    func testSanitizeDropsUnknownAndDuplicateFavorites() {
        let settings = Settings(reciterID: 1, favoriteReciterIDs: [7, 3, 7, 99])
        let sanitized = SettingsStore.sanitized(settings,
                                                reciterIDs: [1, 3, 7],
                                                chapterIDs: [1])
        XCTAssertEqual(sanitized.favoriteReciterIDs, [3, 7])
    }

    func testSanitizeKeepsFavoritesWhenTheReciterListIsUnknown() {
        // An empty list means the bundle could not be read — it must not be
        // read as "nothing is valid", or a failed load would wipe the user's
        // favorites.
        let settings = Settings(favoriteReciterIDs: [5, 2])
        let sanitized = SettingsStore.sanitized(settings, reciterIDs: [], chapterIDs: [])
        XCTAssertEqual(sanitized.favoriteReciterIDs, [2, 5])
    }

    // MARK: khatma target

    func testKhatmaTargetDefaultsToNil() {
        // "Not chosen" — the Home card resolves nil to the active reciter's
        // full mushaf duration at read time.
        XCTAssertNil(SettingsStore.default.khatmaTargetSeconds)
        XCTAssertNil(Settings().khatmaTargetSeconds)
    }

    func testKhatmaTargetSurvivesSaveThenLoad() throws {
        var settings = SettingsStore.default
        settings.khatmaTargetSeconds = 7 * 24 * 3600
        try SettingsStore.save(settings, to: fileURL)
        XCTAssertEqual(SettingsStore.load(from: fileURL).khatmaTargetSeconds, 7 * 24 * 3600)
    }

    func testSettingsWrittenBeforeStage4DecodeWithNoKhatmaTarget() throws {
        // A settings.json from Stage 2 has no khatmaTargetSeconds key. The
        // property is a `var` optional with no custom `init(from:)`, so the
        // synthesized Decodable decodes an absent key as nil instead of
        // failing — and a failed decode would silently drop every other
        // stored choice back to defaults.
        let stage2 = "{\"favoriteReciterIDs\":[3],\"reciterID\":4,\"rate\":1.25,"
            + "\"repeatMode\":\"chapter\",\"resumeChapter\":67,\"resumeMs\":45000,"
            + "\"textSize\":32}"
        try XCTUnwrap(stage2.data(using: .utf8)).write(to: fileURL)

        let loaded = SettingsStore.load(from: fileURL)
        XCTAssertNil(loaded.khatmaTargetSeconds)
        // Proves the file was actually decoded rather than replaced by defaults.
        XCTAssertEqual(loaded.reciterID, 4)
        XCTAssertEqual(loaded.rate, 1.25)
        XCTAssertEqual(loaded.repeatMode, .chapter)
        XCTAssertEqual(loaded.textSize, 32)
        XCTAssertEqual(loaded.resumeChapter, 67)
        XCTAssertEqual(loaded.favoriteReciterIDs, [3])
    }

    func testSanitizeClearsNonPositiveKhatmaTargetsOnly() {
        // Zero would divide by zero and a negative target is nonsense; both
        // mean "not chosen". A value the user chose is left untouched.
        var settings = SettingsStore.default

        settings.khatmaTargetSeconds = 0
        XCTAssertNil(
            SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).khatmaTargetSeconds
        )

        settings.khatmaTargetSeconds = -300
        XCTAssertNil(
            SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).khatmaTargetSeconds
        )

        settings.khatmaTargetSeconds = 86_400
        XCTAssertEqual(
            SettingsStore.sanitized(settings, reciterIDs: [2], chapterIDs: [1]).khatmaTargetSeconds,
            86_400
        )
    }
}
