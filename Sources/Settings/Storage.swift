import Foundation
import QuranCore

/// Every file this app writes, resolved from one place.
///
/// This is deliberately a function of one directory rather than a scattering
/// of paths: stage 3 moves the whole store into an App Group container so the
/// widgets can read the same settings, history and download manifest, and that
/// change must then be one edit, not twenty.
enum Storage {

    /// `Application Support/QuranPlayer`, created if missing.
    ///
    /// Chosen over `Documents` so the audio library does not show up in the
    /// Files app as a pile of `.mp3` files the user could break, and over
    /// `Caches` so a downloaded surah is not deleted behind their back.
    static func directory() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("QuranPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var settingsURL: URL { directory().appendingPathComponent(SettingsStore.fileName) }

    static var manifestURL: URL { directory().appendingPathComponent(DownloadManifestStore.fileName) }

    /// Append-only JSONL listening log (spec §3.6).
    static var historyURL: URL { directory().appendingPathComponent("history.jsonl") }

    /// `Audio/{reciter}/{chapter}.mp3`.
    static var audioDirectory: URL {
        var dir = directory().appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A user may download hundreds of megabytes; it is replaceable, so it
        // must not be pushed into an iCloud backup every week.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    static func audioFile(reciter: Int, chapter: Int) -> URL {
        audioDirectory
            .appendingPathComponent("reciter-\(reciter)", isDirectory: true)
            .appendingPathComponent("\(chapter).mp3")
    }
}
