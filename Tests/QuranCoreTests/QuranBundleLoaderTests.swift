import XCTest
@testable import QuranCore

/// Loads the *real* `QuranData/` through the same object the app uses.
///
/// BundleRoundTripTests proves the individual decoders; this file proves the
/// loader that sits above them — including the directory probe that has to
/// survive two different Xcode resource layouts, since that path cannot be
/// exercised on a machine with no Xcode.
final class QuranBundleLoaderTests: XCTestCase {

    /// Package root, derived from this file's own path (same trick the rest
    /// of the suite uses, so it works from any working directory).
    private static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func makeLoader() throws -> QuranBundleLoader {
        let directory = try XCTUnwrap(
            QuranBundleLoader.locate(in: Self.packageRoot),
            "QuranData/ not found under the package root"
        )
        return try QuranBundleLoader(directory: directory)
    }

    // MARK: directory discovery

    func testLocateFindsTheNestedQuranDataFolder() {
        XCTAssertEqual(
            QuranBundleLoader.locate(in: Self.packageRoot)?.lastPathComponent,
            "QuranData"
        )
    }

    func testLocateFindsAFlattenedBundleToo() throws {
        // XcodeGen may copy the JSON into the bundle root instead of keeping
        // the folder. If `locate` only understood one layout the app would
        // launch to an error screen on a device this machine cannot test.
        let flat = FileManager.default.temporaryDirectory
            .appendingPathComponent("flat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: flat, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: flat) }

        try Data().write(to: flat.appendingPathComponent("chapters.json"))
        XCTAssertEqual(QuranBundleLoader.locate(in: flat), flat)
    }

    func testLocateReturnsNilWhenThereIsNoData() throws {
        let empty = FileManager.default.temporaryDirectory
            .appendingPathComponent("empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }

        XCTAssertNil(QuranBundleLoader.locate(in: empty))
    }

    // MARK: the shipped dataset

    func testLoadsAllChaptersAndReciters() throws {
        let loader = try makeLoader()
        XCTAssertEqual(loader.chapters.count, 114)
        XCTAssertEqual(loader.chapters.first?.id, 1)
        XCTAssertEqual(loader.chapters.last?.id, 114)
        XCTAssertEqual(loader.reciters.count, 11, "recitation 8 404s upstream")
        XCTAssertNotNil(loader.surah(36))
        XCTAssertNil(loader.surah(0))
        XCTAssertNil(loader.surah(115))
        XCTAssertNil(loader.reciter(-1))
    }

    func testEveryChapterHasExactlyItsDeclaredNumberOfVerses() throws {
        let loader = try makeLoader()
        var total = 0
        for chapter in loader.chapters {
            let verses = loader.verses(chapter: chapter.id)
            XCTAssertEqual(
                verses.count, chapter.versesCount,
                "surah \(chapter.id) declares \(chapter.versesCount)"
            )
            total += verses.count
        }
        XCTAssertEqual(total, 6236)
    }

    func testTranslationMatchesVerseCountsEverywhere() throws {
        let loader = try makeLoader()
        for chapter in loader.chapters {
            XCTAssertEqual(
                loader.translation(chapter: chapter.id).count,
                chapter.versesCount,
                "translation for surah \(chapter.id)"
            )
        }
    }

    func testAyahLookupIsOneBasedAndOutOfRangeIsEmpty() throws {
        let loader = try makeLoader()
        XCTAssertTrue(loader.ayahText(chapter: 1, ayah: 1).hasPrefix("بِسْمِ"))
        XCTAssertTrue(loader.ayahText(chapter: 1, ayah: 0).isEmpty)
        XCTAssertEqual(loader.ayahText(chapter: 1, ayah: 8), "")
        XCTAssertEqual(loader.ayahText(chapter: 999, ayah: 1), "")
        XCTAssertEqual(loader.ayahText(chapter: -3, ayah: 1), "")
    }

    func testTimingsExistForEveryReciterAndChapter() throws {
        let loader = try makeLoader()
        let declared = Dictionary(
            uniqueKeysWithValues: loader.chapters.map { ($0.id, $0.versesCount) }
        )
        for reciter in loader.reciters {
            for chapter in loader.chapters {
                let timings = try XCTUnwrap(
                    loader.timings(reciter: reciter.id, chapter: chapter.id),
                    "no timings for reciter \(reciter.id), surah \(chapter.id)"
                )
                XCTAssertEqual(timings.ranges.count, declared[chapter.id],
                               "reciter \(reciter.id), surah \(chapter.id)")
                XCTAssertGreaterThan(timings.durationMs, 0,
                                     "reciter \(reciter.id), surah \(chapter.id)")
                XCTAssertNotNil(URL(string: timings.audioURL),
                                "reciter \(reciter.id), surah \(chapter.id)")
            }
        }
    }

    func testAudioURLsResolveToAbsoluteHTTPSLinks() throws {
        let loader = try makeLoader()
        for reciter in loader.reciters {
            let url = try XCTUnwrap(
                loader.audioURL(reciter: reciter.id, chapter: 1),
                "reciter \(reciter.id)"
            )
            XCTAssertEqual(url.scheme, "https", "reciter \(reciter.id)")
            XCTAssertNotNil(url.host, "reciter \(reciter.id)")
        }
    }

    func testDurationsAreDerivedFromRangesNotUpstreamDuration() throws {
        let loader = try makeLoader()
        let durations = loader.durationsMsByChapter(reciter: 1)
        XCTAssertEqual(durations.count, 114)

        for chapter in loader.chapters {
            let timings = try XCTUnwrap(loader.timings(reciter: 1, chapter: chapter.id))
            XCTAssertEqual(durations[chapter.id], timings.durationMs)
            XCTAssertGreaterThan(durations[chapter.id] ?? 0, 0, "surah \(chapter.id)")
        }

        // The whole mushaf must be hours long, not seconds — a wrong unit
        // here would silently make every "Listed" threshold pass instantly.
        let total = loader.totalDurationMs(reciter: 1)
        XCTAssertGreaterThan(total / 1000 / 3600, 10, "a full recitation is >10h")
        XCTAssertEqual(total, durations.values.reduce(0, +))
    }

    func testUnknownReciterDegradesToEmptyRatherThanTrapping() throws {
        let loader = try makeLoader()
        XCTAssertEqual(loader.timings(reciter: 999, chapter: 1), nil)
        XCTAssertEqual(loader.audioURL(reciter: 999, chapter: 1), nil)
        XCTAssertTrue(loader.durationsMsByChapter(reciter: 999).isEmpty)
        XCTAssertEqual(loader.totalDurationMs(reciter: 999), 0)
        XCTAssertTrue(loader.verses(chapter: 4242).isEmpty)
        XCTAssertTrue(loader.translation(chapter: 4242).isEmpty)
    }

    func testMissingFileIsADescriptiveError() throws {
        let bare = FileManager.default.temporaryDirectory
            .appendingPathComponent("bare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bare) }

        XCTAssertThrowsError(try QuranBundleLoader(directory: bare)) { error in
            guard case QuranBundleLoader.LoadError.fileMissing(let name) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(name, "chapters.json")
        }
    }
}
