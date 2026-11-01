import QuranCore
import SwiftUI

/// Destinations reachable by pushing inside any tab's `NavigationStack`.
///
/// There is deliberately no shared path binding: each tab owns its own stack,
/// so a reciter opened from Home does not appear on top of Settings when the
/// user switches tabs.
enum Route: Hashable {
    case reciterDetail(Int)
    case allSurahs
    case activity
    case mushaf(Int)
}

/// The four tabs plus the app's one bottom bar.
///
/// The system tab bar is hidden and `BottomBarView` supplies both the tab
/// strip and the now-playing strip on the same surface. That is the whole
/// point of the layout: one bar at the bottom, permanently, instead of a
/// mini-player stacked on top of a tab bar.
///
/// The bar is a `safeAreaInset` on the `TabView` rather than an overlay, so
/// every screen's scroll content ends above it without any screen knowing the
/// bar exists — including new tabs added later.
struct RootView: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        TabView(selection: $env.tab) {
            tabRoot { HomeView(env: env) }
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppEnvironment.Tab.home)

            tabRoot { RecitersView(env: env) }
                .tabItem { Label("Reciters", systemImage: "person.2.fill") }
                .tag(AppEnvironment.Tab.reciters)

            tabRoot { MushafView(env: env) }
                .tabItem { Label("Mushaf", systemImage: "book.closed.fill") }
                .tag(AppEnvironment.Tab.mushaf)

            tabRoot { SettingsView(env: env) }
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppEnvironment.Tab.settings)
        }
        .tint(Theme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomBarView(env: env)
        }
        .fullScreenCover(item: $env.cover) { cover in
            switch cover {
            case .nowPlaying:
                NowPlayingView(env: env)
            }
        }
    }

    private func tabRoot<Root: View>(@ViewBuilder root: () -> Root) -> some View {
        NavigationStack {
            root()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .reciterDetail(let id):
                        ReciterDetailView(env: env, reciterID: id)
                    case .allSurahs:
                        AllSurahsView(env: env)
                    case .activity:
                        ActivityView(env: env)
                    case .mushaf(let chapter):
                        MushafReaderView(env: env, chapter: chapter)
                    }
                }
        }
        // One bar only. Without this the system tab bar would still be laid
        // out under the custom one, leaving two rows and an empty safe area.
        .toolbar(.hidden, for: .tabBar)
    }
}
