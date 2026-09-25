import Foundation
import WidgetKit

/// The slice of playback state a widget can see.
///
/// A widget runs in its own process with its own sandbox: it cannot reach
/// `AppEnvironment`, `PlaybackEngine`, or the app's `UserDefaults`. The App
/// Group suite below is the only door between the two, and spec §9 flags it as
/// the one part of the widget work that is *expected* to work under free
/// personal-team provisioning but is unverified until it runs on the device.
///
/// Everything is therefore written to degrade rather than fail:
///
/// - `UserDefaults(suiteName:)` usually returns `nil` when the entitlement is
///   missing after Sideloadly re-signs the bundle — but a non-`nil` store is
///   *not* proof the group works, since the same call can hand back a private
///   suite only this process sees. Both `write` and `read` return quietly when
///   the door is shut, and the widget's read is the thing that proves it.
/// - The widget treats a missing snapshot as "the app has never played" and
///   renders its idle state instead of a blank tile or a crash.
///
/// Deliberately *not* a JSON file in a shared container: a suite is one line
/// to open, needs no directory to create, and cannot be left half-written by a
/// widget that happens to be reading at the same moment.
enum WidgetBridge {

    /// Must start with `group.` or it is an ordinary suite rather than an App
    /// Group, and two sandboxes cannot see each other's ordinary suites.
    static let suiteName = "group.com.quranplayer"
    private static let snapshotKey = "snapshot"

    /// What the widget shows: the surah and reciter last played. No position
    /// and no timestamps — spec §9 asks for "last listened surah, reciter",
    /// and a value that goes stale is a value someone eventually has to expire.
    struct Snapshot: Codable, Equatable, Sendable {
        var chapterID: Int
        var reciterID: Int
    }

    /// Store the snapshot and ask the system to redraw both widgets.
    ///
    /// Called when playback starts a surah, not on every position tick: a
    /// timeline reload is cheap but is also a system round-trip, and the
    /// surah and reciter are the only two fields a widget renders.
    ///
    /// An *identical* snapshot skips the reload outright. `engine.play` fires
    /// on every retry and on every skip in a chain, and WidgetKit grants a
    /// finite number of reloads per day — spending them redrawing the same
    /// two values would leave the widget frozen by evening (spec §9).
    static func record(chapterID: Int, reciterID: Int) {
        let snapshot = Snapshot(chapterID: chapterID, reciterID: reciterID)
        guard read() != snapshot else { return }
        write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func write(_ snapshot: Snapshot) {
        guard let store = UserDefaults(suiteName: suiteName) else { return }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        store.set(data, forKey: snapshotKey)
    }

    /// The last thing played, or `nil` when nothing has played or the group
    /// cannot be opened.
    static func read() -> Snapshot? {
        guard let store = UserDefaults(suiteName: suiteName),
              let data = store.data(forKey: snapshotKey) else { return nil }
        // A snapshot encoded by an older build must not take the widget down.
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }
}
