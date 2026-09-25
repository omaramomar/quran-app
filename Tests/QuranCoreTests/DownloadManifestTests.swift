import XCTest
@testable import QuranCore

final class DownloadManifestTests: XCTestCase {

    private var fileURL: URL!

    override func setUpWithError() throws {
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("downloads-\(UUID().uuidString).json")
    }

    override func tearDownWithError() throws {
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    func testRecordingMakesAChapterDownloaded() {
        var manifest = DownloadManifest()
        XCTAssertEqual(manifest.state(reciter: 2, chapter: 1), nil)

        manifest.record(reciter: 2, chapter: 1, bytes: 1234)
        XCTAssertEqual(manifest.state(reciter: 2, chapter: 1), .downloaded(bytes: 1234))
        XCTAssertEqual(manifest.bytes(reciter: 2, chapter: 1), 1234)
        XCTAssertTrue(manifest.state(reciter: 2, chapter: 1)?.isDownloaded ?? false)
    }

    func testNegativeByteCountIsIgnoredRatherThanCorruptingTotals() {
        var manifest = DownloadManifest()
        manifest.record(reciter: 2, chapter: 1, bytes: -5)
        XCTAssertNil(manifest.state(reciter: 2, chapter: 1))
        XCTAssertEqual(manifest.totalBytes, 0)
    }

    func testRemoveClearsTheEntryAndEmptyReciterBuckets() {
        var manifest = DownloadManifest()
        manifest.record(reciter: 2, chapter: 1, bytes: 100)
        manifest.record(reciter: 2, chapter: 2, bytes: 200)

        manifest.remove(reciter: 2, chapter: 1)
        XCTAssertNil(manifest.state(reciter: 2, chapter: 1))
        XCTAssertEqual(manifest.chapters(reciter: 2), [2])
        XCTAssertEqual(manifest.totalBytes(reciter: 2), 200)

        manifest.remove(reciter: 2, chapter: 2)
        XCTAssertEqual(manifest.totalBytes(reciter: 2), 0)
        XCTAssertEqual(manifest.totalBytes, 0)
        // Removing something that was never there must not throw or invent
        // an empty bucket.
        manifest.remove(reciter: 99, chapter: 99)
        XCTAssertNil(manifest.bytes(reciter: 99, chapter: 99))
    }

    func testTotalsAreComputedFromTheManifestNotFromTheDirectory() {
        var manifest = DownloadManifest()
        manifest.record(reciter: 2, chapter: 1, bytes: 100)
        manifest.record(reciter: 2, chapter: 2, bytes: 250)
        manifest.record(reciter: 4, chapter: 1, bytes: 5)

        XCTAssertEqual(manifest.chapters(reciter: 2), [1, 2])
        XCTAssertEqual(manifest.chapters(reciter: 4), [1])
        XCTAssertEqual(manifest.totalBytes(reciter: 2), 350)
        XCTAssertEqual(manifest.totalBytes, 355)
    }

    func testIntegrityPassesOnlyWhenLengthsMatchExactly() {
        var manifest = DownloadManifest()
        manifest.record(reciter: 2, chapter: 1, bytes: 1000)

        XCTAssertNil(manifest.integrityProblem(reciter: 2, chapter: 1, actualBytes: 1000))
        XCTAssertNotNil(
            manifest.integrityProblem(reciter: 2, chapter: 1, actualBytes: 999),
            "a truncated file must be rejected"
        )
        XCTAssertNotNil(
            manifest.integrityProblem(reciter: 2, chapter: 1, actualBytes: 1001),
            "an over-long file is corrupt too, not merely bigger"
        )
        XCTAssertNotNil(
            manifest.integrityProblem(reciter: 2, chapter: 2, actualBytes: 0),
            "an unrecorded file must never count as downloaded"
        )
    }

    func testPersistenceRoundTripsThroughJSON() throws {
        var manifest = DownloadManifest()
        manifest.record(reciter: 11, chapter: 114, bytes: 987_654)
        manifest.record(reciter: 1, chapter: 1, bytes: 42)

        try DownloadManifestStore.save(manifest, to: fileURL)
        let loaded = DownloadManifestStore.load(from: fileURL)
        XCTAssertEqual(loaded, manifest)
        XCTAssertEqual(loaded.bytes(reciter: 11, chapter: 114), 987_654)
    }

    func testMissingOrCorruptManifestMeansNothingIsDownloaded() {
        XCTAssertEqual(DownloadManifestStore.load(from: fileURL), DownloadManifest())

        let garbage: URL = fileURL
        try? "[]} not json".data(using: .utf8)!.write(to: garbage)
        XCTAssertEqual(DownloadManifestStore.load(from: garbage), DownloadManifest())
    }

    func testSaveCreatesMissingIntermediateDirectories() throws {
        let nested = fileURL
            .appendingPathComponent("a", isDirectory: true)
            .appendingPathComponent("downloads.json")
        try DownloadManifestStore.save(DownloadManifest(), to: nested)
        XCTAssertTrue(FileManager.default.fileExists(atPath: nested.path))
        try? FileManager.default.removeItem(at: nested.deletingLastPathComponent())
    }
}
