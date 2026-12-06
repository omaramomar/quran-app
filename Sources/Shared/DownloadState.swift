import Foundation

/// Lifecycle of a single surah's downloaded audio file.
///
/// Pure state machine: no `URL`, no `URLSession`, no file system. The app feeds
/// it events observed from a download task and renders whatever it returns.
public enum DownloadState: Equatable, Sendable {
    case notDownloaded
    case queued
    case downloading(progress: Double)
    case downloaded(bytes: Int)
    case failed(reason: String)

    public enum Event: Equatable, Sendable {
        case queued, started, progress(Double), finished(bytes: Int),
             failed(String), deleted
    }

    /// Returns the next state, or `self` when the event is not legal from here.
    public func applying(_ event: Event) -> DownloadState {
        switch (self, event) {
        case (_, .deleted):
            return .notDownloaded
        case (.notDownloaded, .queued), (.failed, .queued):
            return .queued
        case (.queued, .started):
            return .downloading(progress: 0)
        case (.downloading(let current), .progress(let next)):
            // URLSession callbacks can arrive out of order; never go backwards.
            return .downloading(progress: min(1.0, max(current, next)))
        case (.queued, .progress(let next)):
            return .downloading(progress: min(1.0, max(0, next)))
        case (.queued, .finished(let bytes)), (.downloading, .finished(let bytes)):
            return .downloaded(bytes: bytes)
        case (.queued, .failed(let reason)), (.downloading, .failed(let reason)):
            return .failed(reason: reason)
        default:
            // Stale or illegal event: a finished item stays finished, an idle
            // item stays idle.
            return self
        }
    }

    public var isDownloaded: Bool {
        if case .downloaded = self { return true }
        return false
    }

    /// Fraction to show on a progress bar: 0 unless actively downloading.
    public var progress: Double {
        if case .downloading(let value) = self { return value }
        return 0
    }
}
