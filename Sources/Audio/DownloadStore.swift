import Foundation
import QuranCore

/// Shared, observable holder for the download manifest.
///
/// Two components need it — the playback engine reads it to decide between a
/// local file and a stream, and the download manager writes it when a transfer
/// completes — so it is a reference type rather than a value passed around
/// and copied. All mutation goes through here, and every mutation persists.
@MainActor
final class DownloadStore: ObservableObject {

    @Published private(set) var manifest: DownloadManifest

    private let url: URL

    init(url: URL = Storage.manifestURL) {
        self.url = url
        self.manifest = DownloadManifestStore.load(from: url)
    }

    func record(reciter: Int, chapter: Int, bytes: Int) {
        manifest.record(reciter: reciter, chapter: chapter, bytes: bytes)
        save()
    }

    func remove(reciter: Int, chapter: Int) {
        manifest.remove(reciter: reciter, chapter: chapter)
        save()
    }

    func state(reciter: Int, chapter: Int) -> DownloadState? {
        manifest.state(reciter: reciter, chapter: chapter)
    }

    func chapters(reciter: Int) -> [Int] {
        manifest.chapters(reciter: reciter)
    }

    private func save() {
        try? DownloadManifestStore.save(manifest, to: url)
    }
}
