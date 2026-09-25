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
struct QuranPlayerApp: App {
    @State private var environment: AppEnvironment?
    @State private var loadFailure: String?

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
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let environment {
            RootView(env: environment)
        } else if let loadFailure {
            failure(message: loadFailure)
        } else {
            ZStack {
                Theme.bgPrimary.ignoresSafeArea()
                ProgressView().tint(Theme.accent)
            }
        }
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
