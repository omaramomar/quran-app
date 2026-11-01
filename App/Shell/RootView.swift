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

/// The four tabs plus the persistent mini-player (spec §4, §8).
///
/// The mini-player is attached as a `safeAreaInset` on each tab's stack rather
/// than overlaid in a `ZStack`: that one call both floats it above the system
/// tab bar and insets the scroll content behind it, so no screen needs to know
/// the mini-player exists.
///
/// The bar itself is `MiniPlayerView` as it has always been — this view only
/// decides where it is anchored.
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerView(env: env)
        }
    }
}
