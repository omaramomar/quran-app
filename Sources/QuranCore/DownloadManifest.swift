import Foundation

/// What is actually on disk, per `(reciter, chapter)`.
///
/// Spec 3.5 and 10: storage totals are computed from this manifest and never
/// by walking the directory, and a file whose byte length disagrees with it
/// is treated as corrupt, deleted, and re-downloaded on next play.
public struct DownloadManifest: Codable, Equatable, Sendable {

    /// `reciter id -> chapter -> byte length on disk`.
    public private(set) var entries: [Int: [Int: Int]]

    public init(entries: [Int: [Int: Int]] = [:]) {
        self.entries = entries
    }

    public mutating func record(reciter: Int, chapter: Int, bytes: Int) {
        guard bytes >= 0 else { return }
        entries[reciter, default: [:]][chapter] = bytes
    }

    public mutating func remove(reciter: Int, chapter: Int) {
        entries[reciter]?[chapter] = nil
        if entries[reciter]?.isEmpty == true { entries[reciter] = nil }
    }

    /// Recorded byte length, or `nil` when the file is not recorded at all.
    public func bytes(reciter: Int, chapter: Int) -> Int? {
        entries[reciter]?[chapter]
    }

    public func chapters(reciter: Int) -> [Int] {
        (entries[reciter] ?? [:]).keys.sorted()
    }

    /// `.downloaded(bytes:)` when recorded, `nil` otherwise. Runtime states
    /// (`queued`, `downloading`, `failed`) never live in the manifest — they
    /// are ephemeral and belong to `DownloadState`.
    public func state(reciter: Int, chapter: Int) -> DownloadState? {
        guard let bytes = bytes(reciter: reciter, chapter: chapter) else { return nil }
        return .downloaded(bytes: bytes)
    }

    public func totalBytes(reciter: Int) -> Int {
        (entries[reciter] ?? [:]).values.reduce(0, +)
    }

    public var totalBytes: Int {
        entries.values.reduce(0) { $0 + $1.values.reduce(0, +) }
    }

    /// `nil` when the file on disk is exactly the length recorded, otherwise
    /// the reason it must be deleted. An unrecorded file is a problem too: it
    /// is either orphaned or written by an interrupted session, and it must
    /// never be presented as playable while the totals say otherwise.
    public func integrityProblem(reciter: Int, chapter: Int, actualBytes: Int) -> String? {
        guard let expected = bytes(reciter: reciter, chapter: chapter) else {
            return "no download recorded for reciter \(reciter) surah \(chapter)"
        }
        guard actualBytes == expected else {
            return "expected \(expected) bytes for reciter \(reciter) surah \(chapter), found \(actualBytes)"
        }
        return nil
    }
}

/// Persistence for the manifest. Corrupt or missing reads mean "nothing is
/// downloaded", which is safe: the worst case is a redundant download, never
/// a crash or a file played as if it were whole.
public enum DownloadManifestStore {

    public static let fileName = "downloads.json"

    public static func load(from url: URL) -> DownloadManifest {
        guard let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(DownloadManifest.self, from: data)
        else { return DownloadManifest() }
        return manifest
    }

    public static func save(_ manifest: DownloadManifest, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(manifest)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}
