import XCTest
@testable import QuranCore

/// Reciter identity is stable by ID, never by display name. These guards keep
/// Ali Jaber distinct from similarly named collections and make sure the
/// Arabic metadata travels with the record.
final class ReciterMetadataTests: XCTestCase {
    private static var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func loader() throws -> QuranBundleLoader {
        let directory = try XCTUnwrap(
            QuranBundleLoader.locate(in: Self.packageRoot),
            "QuranData not found under the package root"
        )
        return try QuranBundleLoader(directory: directory)
    }

    func testReciterIDsAreUnique() throws {
        let reciters = try loader().reciters
        XCTAssertEqual(Set(reciters.map(\.id)).count, reciters.count)
    }

    func testAbdulBasitUsesRequestedDisplayName() throws {
        let reciter = try XCTUnwrap(
            try loader().reciters.first { $0.id == 2 }
        )
        XCTAssertEqual(reciter.name, "Abdul Basit 'Abd us-Samad")
    }

    func testAliJaberHasCanonicalIdentity() throws {
        let reciter = try XCTUnwrap(
            try loader().reciters.first { $0.id == 24 }
        )
        XCTAssertEqual(reciter.name, "Ali Jaber")
        XCTAssertEqual(reciter.arabicName, "علي جابر")
    }

    func testDisplayNameNeverBorrowsAnotherReciter() throws {
        let reciters = try loader().reciters
        XCTAssertEqual(reciters.filter { $0.displayName == "Ali Jaber" }.count, 1)
        XCTAssertFalse(reciters.contains { $0.id == 24 && $0.name != "Ali Jaber" })
    }
}
