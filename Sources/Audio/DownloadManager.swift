import Combine
import Foundation
import QuranCore

/// Per-surah downloads over a background `URLSession` (spec §3.5).
///
/// The class is `@MainActor` because its published state drives list cells,
/// but the `URLSessionDownloadDelegate` methods are `nonisolated` — they run
/// on the session's own queue and hop back. `didFinishDownloadingTo` in
/// particular **must** move the file before returning, because the session
/// deletes the temporary file the moment the callback returns; that is why the
/// move happens inline instead of inside a `Task`.
@MainActor
final class DownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {

    struct Key: Hashable {
        let reciter: Int
        let chapter: Int
    }

    /// Runtime state: queued, in flight, finished, failed. Seeded from the
    /// manifest on launch so a downloaded surah stays downloaded across runs.
    @Published private(set) var states: [Key: DownloadState] = [:]

    static let sessionIdentifier = "com.quranplayer.app.downloads"
    /// Same floor the data pipeline uses: a valid mp3 is never this small, so
    /// an error page or a truncated response can never be recorded as audio.
    static let minimumValidBytes = 50_000

    private let loader: QuranBundleLoader
    private let store: DownloadStore
    private var session: URLSession!
    private var tasks: [Key: URLSessionDownloadTask] = [:]

    /// Batch queue for "Download all": keys waiting for a free slot.
    /// `enqueue` starts a transfer the moment it is called, so a 114-surah
    /// tap must not call it 114 times — the queue feeds `maximumConcurrent`
    /// transfers and refills as each one finishes.
    private var batchQueue: [Key] = []
    private static let maximumConcurrent = 3

    init(loader: QuranBundleLoader, store: DownloadStore) {
        self.loader = loader
        self.store = store
        super.init()

        // Seed from what is actually on disk, so a relaunch does not show a
        // downloaded surah as "not downloaded" until the user taps it.
        for reciter in loader.reciters {
            for chapter in store.chapters(reciter: reciter.id) {
                if let state = store.state(reciter: reciter.id, chapter: chapter) {
                    states[Key(reciter: reciter.id, chapter: chapter)] = state
                }
            }
        }

        let configuration = URLSessionConfiguration.background(
            withIdentifier: Self.sessionIdentifier
        )
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)

        reattachPendingTasks()
    }

    // MARK: - Query

    func state(reciter: Int, chapter: Int) -> DownloadState {
        states[Key(reciter: reciter, chapter: chapter)] ?? .notDownloaded
    }

    func downloadedChapters(reciter: Int) -> [Int] {
        store.chapters(reciter: reciter)
    }

    /// How many of this reciter's surahs are queued or transferring right
    /// now — the batch-progress readout ("Downloading 60/114").
    func activeCount(reciter: Int) -> Int {
        batchQueue.filter { $0.reciter == reciter }.count
            + tasks.keys.filter { $0.reciter == reciter }.count
    }

    // MARK: - Commands

    func enqueue(reciter: Int, chapter: Int) {
        let key = Key(reciter: reciter, chapter: chapter)

        guard loader.audioURL(reciter: reciter, chapter: chapter) != nil else {
            states[key] = .failed(reason: "Not available for this reciter")
            return
        }
        if state(reciter: reciter, chapter: chapter).isDownloaded { return }
        if tasks[key] != nil { return }
        if batchQueue.contains(key) { return }

        states[key] = (states[key] ?? .notDownloaded).applying(.queued)
        batchQueue.append(key)
        pump()
    }

    /// "Download all": queues every missing surah behind the concurrency
    /// cap instead of opening 114 connections at once. Already-downloaded
    /// and in-flight surahs are skipped, so it doubles as "resume".
    func enqueueAll(reciter: Int) {
        for chapter in loader.chapterIDs {
            enqueue(reciter: reciter, chapter: chapter)
        }
    }

    /// Stops the whole batch for one reciter: waiting entries leave the
    /// queue as cancelled, in-flight transfers are cancelled per key.
    func cancelAll(reciter: Int) {
        for key in batchQueue where key.reciter == reciter {
            states[key] = (states[key] ?? .notDownloaded).applying(.failed("Cancelled"))
        }
        batchQueue.removeAll { $0.reciter == reciter }
        // Snapshot: `cancel` mutates `tasks`, so iterating the live keys
        // view would trap mid-loop.
        for key in Array(tasks.keys) where key.reciter == reciter {
            cancel(reciter: key.reciter, chapter: key.chapter)
        }
    }

    /// Starts queued transfers until the concurrency cap is reached.
    /// Called after every enqueue and every task completion.
    private func pump() {
        while tasks.count < Self.maximumConcurrent, let key = batchQueue.first {
            batchQueue.removeFirst()
            guard let remote = loader.audioURL(reciter: key.reciter, chapter: key.chapter) else {
                states[key] = .failed(reason: "Not available for this reciter")
                continue
            }
            let task = session.downloadTask(with: remote)
            task.taskDescription = "\(key.reciter):\(key.chapter)"
            tasks[key] = task
            states[key] = (states[key] ?? .queued).applying(.started)
            task.resume()
        }
    }

    func retry(reciter: Int, chapter: Int) {
        let key = Key(reciter: reciter, chapter: chapter)
        if case .failed = state(reciter: reciter, chapter: chapter) {
            states[key] = .notDownloaded
        }
        enqueue(reciter: reciter, chapter: chapter)
    }

    func cancel(reciter: Int, chapter: Int) {
        let key = Key(reciter: reciter, chapter: chapter)
        tasks[key]?.cancel()
        tasks[key] = nil
        states[key] = (states[key] ?? .notDownloaded).applying(.failed("Cancelled"))
        pump()
    }

    /// Removes the file, the manifest record, and any in-flight task.
    func remove(reciter: Int, chapter: Int) {
        let key = Key(reciter: reciter, chapter: chapter)
        tasks[key]?.cancel()
        tasks[key] = nil
        try? FileManager.default.removeItem(at: Storage.audioFile(reciter: reciter, chapter: chapter))
        store.remove(reciter: reciter, chapter: chapter)
        states[key] = .notDownloaded
        pump()
    }

    // MARK: - Launch

    /// Picks up transfers that were still running when the app was last
    /// suspended or killed, so a half-finished surah does not silently stall.
    private func reattachPendingTasks() {
        session.getAllTasks { [weak self] all in
            Task { @MainActor in
                guard let self else { return }
                for task in all {
                    guard let description = task.taskDescription,
                          let key = Self.key(from: description) else { continue }
                    self.tasks[key] = task as? URLSessionDownloadTask
                    if let download = task as? URLSessionDownloadTask, download.state == .running {
                        self.states[key] = (self.states[key] ?? .notDownloaded).applying(.started)
                    }
                }
            }
        }
    }

    /// `nonisolated` because it is called from the session's own queue.
    private nonisolated static func key(from description: String) -> Key? {
        let parts = description.split(separator: ":")
        guard parts.count == 2,
              let reciter = Int(parts[0]), let chapter = Int(parts[1])
        else { return nil }
        return Key(reciter: reciter, chapter: chapter)
    }

    // MARK: - URLSessionDownloadDelegate (runs on the session queue)

    nonisolated func urlSession(_ session: URLSession,
                                downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        guard let description = downloadTask.taskDescription,
              let key = Self.key(from: description) else { return }

        let fraction: Double
        if totalBytesExpectedToWrite > 0 {
            fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        } else {
            fraction = 0
        }

        Task { @MainActor in
            self.states[key] = (self.states[key] ?? .notDownloaded)
                .applying(.progress(min(max(fraction, 0), 1)))
        }
    }

    /// The file is only valid for the duration of this callback, so it is
    /// moved here, synchronously, before any hop to the main actor.
    nonisolated func urlSession(_ session: URLSession,
                                downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        guard let description = downloadTask.taskDescription,
              let key = Self.key(from: description) else { return }

        let destination = Storage.audioFile(reciter: key.reciter, chapter: key.chapter)

        let result: (bytes: Int, error: String?)
        do {
            let size = try FileManager.default.attributesOfItem(atPath: location.path)[.size] as? Int ?? 0
            if size < Self.minimumValidBytes {
                try? FileManager.default.removeItem(at: location)
                result = (0, "Download looks incomplete")
            } else {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: location, to: destination)
                result = (size, nil)
            }
        } catch {
            result = (0, error.localizedDescription)
        }

        Task { @MainActor in
            if let reason = result.error {
                self.states[key] = (self.states[key] ?? .notDownloaded).applying(.failed(reason))
                // The transfer itself finished; only validation failed, so
                // `didCompleteWithError` will see `error == nil` and return
                // early without unregistering. Leaving this task here would
                // make `enqueue`'s `tasks[key] != nil` guard block every
                // Retry for this key until the app is relaunched.
                self.tasks[key] = nil
                self.pump()
                return
            }
            self.store.record(reciter: key.reciter, chapter: key.chapter, bytes: result.bytes)
            self.states[key] = (self.states[key] ?? .notDownloaded).applying(.finished(bytes: result.bytes))
            self.tasks[key] = nil
            self.pump()
        }
    }

    nonisolated func urlSession(_ session: URLSession,
                                task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let error else { return }
        guard let description = task.taskDescription,
              let key = Self.key(from: description) else { return }

        let nsError = error as NSError
        let cancelled = nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
        let reason = cancelled
            ? "Cancelled"
            : (nsError.localizedDescription.isEmpty ? "Download failed" : nsError.localizedDescription)

        Task { @MainActor in
            self.states[key] = (self.states[key] ?? .notDownloaded).applying(.failed(reason))
            self.tasks[key] = nil
            self.pump()
        }
    }
}
