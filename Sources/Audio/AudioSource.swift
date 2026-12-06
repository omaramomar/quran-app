import Foundation
import QuranCore

/// Resolves "which URL should play for (reciter, chapter)".
///
/// Local file if it exists *and* its byte length matches the manifest,
/// otherwise the streaming URL. Spec §10 is explicit that a size mismatch is
/// a corrupt file: it is deleted here and re-downloaded on the next explicit
/// download, while playback falls back to streaming rather than stopping.
struct AudioSource {

    enum Resolved: Equatable {
        case local(URL)
        case stream(URL)
        /// Spec §10: `Not available for this reciter` — a real state, not a crash.
        case unavailable(String)
    }

    let loader: QuranBundleLoader

    func localFile(reciter: Int, chapter: Int) -> URL {
        Storage.audioFile(reciter: reciter, chapter: chapter)
    }

    func resolve(reciter: Int, chapter: Int, manifest: DownloadManifest) -> Resolved {
        let file = localFile(reciter: reciter, chapter: chapter)

        if let size = fileSize(at: file) {
            if manifest.integrityProblem(reciter: reciter, chapter: chapter, actualBytes: size) != nil {
                // The manifest and the disk disagree, so the file is not the
                // one that was verified. Deleting it is the documented
                // recovery; streaming keeps playback working meanwhile.
                try? FileManager.default.removeItem(at: file)
            } else {
                return .local(file)
            }
        }

        if let url = loader.audioURL(reciter: reciter, chapter: chapter) {
            return .stream(url)
        }
        return .unavailable("Not available for this reciter")
    }

    /// `nil` when the file does not exist — an unreadable file must not be
    /// reported as zero bytes, because a zero-byte file is exactly what an
    /// interrupted write leaves behind and it must be treated as absent.
    func fileSize(at url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int
        else { return nil }
        return size
    }
}
