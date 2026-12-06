import QuranCore
import SwiftUI

/// Entry point.
///
/// Booting is deferred to `MainActor.run` rather than done in `init` so the
/// isolation is explicit: `AppEnvironment` and everything it constructs are
/// main-actor isolated, and this way the compiler never has to infer whether
/// SwiftUI made `App.init` isolated too.
///
/// The only way boot can fail is the bundled dataset failing to read — a case
/// the CI build already refuses to package. Stating that plainly beats
/// presenting a shell of tabs with nothing behind them (spec §10).
@main
struct QuranApp: App {
    @State private var environment: AppEnvironment?
    @State private var loadFailure: String?
    /// Set by the widget's `widgetURL` (spec §9, "Back to play") and acted on
    /// the moment an environment exists. Held as state rather than dispatched
    /// immediately because the URL can arrive before boot finishes, and
    /// dropping it would leave a widget tap that opens the app and does
    /// nothing — the one outcome worse than a slow start.
    @State private var wantsPlay = false

    var body: some Scene {
        WindowGroup {
            content
                .task {
                    await MainActor.run {
                        guard environment == nil, loadFailure == nil else { return }
                        do {
                            environment = try AppEnvironment()
                        } catch {
                            loadFailure = (error as? QuranBundleLoader.LoadError)?.description
                                ?? String(describing: error)
                        }
                    }
                    playIfRequested()
                }
                .onOpenURL { url in
                    // Accepted: a tap that lands before boot finishes latches
                    // into `wantsPlay` and is honoured on the first
                    // `.onAppear`, a beat late — booting here instead would
                    // race the `.task` above for the same work.
                    guard url.scheme == "quranplayer", url.host == "play" else { return }
                    wantsPlay = true
                    playIfRequested()
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let environment {
            ContentView(env: environment)
                // Fires the first time an environment exists, which is the
                // remaining case: a tap that arrived before boot completed.
                .onAppear { playIfRequested() }
        } else if let loadFailure {
            failure(message: loadFailure)
        } else {
            ZStack {
                Theme.bgPrimary.ignoresSafeArea()
                ProgressView().tint(Theme.accent)
            }
        }
    }

    /// Resume the last position and start it (spec §9's `Back to play`).
    ///
    /// Deliberately not `settings`-driven playback on an ordinary launch —
    /// spec §10 restores the position without autoplaying — because a widget
    /// tap is an explicit request to play, not a relaunch.
    private func playIfRequested() {
        guard wantsPlay, let environment else { return }
        wantsPlay = false
        // A tap while audio is already running has nothing to resume: the app
        // coming forward *is* the outcome, and `resumeLastPosition()` would
        // tear down a live AVPlayerItem to restart it at the same instant —
        // an audible gap for no change in position. Buffering counts too: the
        // item is live and already has a play command, so tearing it down
        // would throw away the progress it is making.
        guard !environment.engine.isPlaying, !environment.engine.isBuffering else { return }
        environment.resumeLastPosition()
    }

    private func failure(message: String) -> some View {
        VStack(spacing: Theme.spacingMd) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: Theme.stateIconSize, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("Quran data missing")
                .font(Theme.cardTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(message)
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                // Wider than the 16pt gutter: the copy is a sentence that has
                // to wrap into a readable measure, and this screen is the one
                // place the app is allowed to be airy rather than dense.
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bgPrimary.ignoresSafeArea())
    }
}
