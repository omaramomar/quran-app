import XCTest
import Foundation

/// QuranCore must stay compilable and testable on a machine with no Xcode —
/// that is the only way this project can be verified before it ships.
///
/// If this test fails, someone imported an Apple-only framework into the core
/// and local verification is silently gone. Fix the import; do not delete the
/// test.
final class ImportGuardTests: XCTestCase {

    private static let banned = ["UIKit", "AVFoundation", "SwiftUI", "WidgetKit", "Combine"]

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/QuranCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
    }

    func testNoAppleOnlyFrameworksAreImported() throws {
        let sources = packageRoot.appendingPathComponent("Sources/Shared")
        // Only the data layer must stay Apple-free; Sources/Shared/UI is app code.
        let files = try swiftFiles(under: sources)

        XCTAssertFalse(files.isEmpty, "no source files found under Sources/")

        var offenders: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for framework in Self.banned where text.contains("import \(framework)") {
                offenders.append("\(file.lastPathComponent): \(framework)")
            }
        }
        XCTAssertTrue(offenders.isEmpty, "Apple-only imports found: \(offenders)")
    }

    func testPackageRootIsTheExpectedDirectory() throws {
        // Guards against #filePath moving and the guard above silently passing
        // because it scanned an empty folder.
        let manifest = packageRoot.appendingPathComponent("Package.swift")
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path),
                      "Import guard is scanning the wrong directory: \(packageRoot.path)")
    }

    private func swiftFiles(under directory: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        var found: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard !url.path.contains("/UI/") else { continue }
            found.append(url)
        }
        return found
    }
}
