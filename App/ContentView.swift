import QuranCore
import SwiftUI
import UIKit

/// Destinations reachable by pushing inside any tab's `NavigationStack`.
///
/// `ContentView` keeps one path per tab, so a reciter opened from Home does
/// not appear on top of Settings when the user switches tabs.
enum Route: Hashable {
    case reciterDetail(Int)
    case allSurahs
    case activity
}

/// The six destinations plus the unified control pill (spec §4, §8).
///
/// The system tab bar is hidden and its destinations are drawn inside
/// `UnifiedControlPill` instead. That is the whole point of this screen: the
/// player and the navigation are one surface, not a bar above a bar.
///
/// `TabView` holds only the first five destinations. A sixth child pushes
/// UIKit past its five-tab limit, which secretly wraps the last two tabs in a
/// "More" navigation controller even with the tab bar hidden — leaving a
/// stray More menu behind a left-edge swipe. Settings therefore lives beside
/// the `TabView` in the same stack and swaps in when it is selected, so every
/// tab still keeps its own `NavigationStack` state.
///
/// Each stack's path is bound to `paths` so a second tap on the destination
/// the pill already shows can pop that stack back to its root.
///
/// The pill is attached as a `safeAreaInset` on each stack rather than
/// overlaid: that one call both floats it above the home indicator and insets
/// the scroll content behind it, so no screen needs to know the pill exists.
///
/// Now Playing is presented as a window-filling overlay instead of a
/// `fullScreenCover`. The cover's zoom is system-timed with no duration
/// control; this presentation grows the reciter portrait out of the pill's
/// thumbnail and fades the player in as the portrait settles, which is the one
/// thing the old presentation could not do. Playback lives on
/// `AppEnvironment`, so opening and closing never touches the audio.
struct ContentView: View {
    @ObservedObject var env: AppEnvironment

    /// One navigation path per tab, so tapping the pill's current tab can
    /// empty that stack without touching any other. Lives here rather than in
    /// `tabRoot` because Settings sits outside `TabView` and still needs the
    /// same pop-to-root behaviour.
    @State private var paths: [AppEnvironment.Tab: NavigationPath] = [:]
    /// The last tab hosted inside `TabView`. While Settings is showing, the
    /// hidden tab view keeps selecting this one so its state stays intact.
    @State private var lastListedTab: AppEnvironment.Tab = .home
    /// Settings joins the hierarchy only once visited, then stays mounted so
    /// a pushed page survives switching away and back.
    @State private var settingsVisited = false

    /// The pill thumbnail's frame in window coordinates, republished by the
    /// pill whenever its layout changes. This is where the portrait starts.
    @State private var nowPlayingSource: CGRect = .zero

    /// Mounted separately from `env.cover` so the overlay can finish shrinking
    /// into the pill before SwiftUI removes it.
    @State private var nowPlayingMounted = false
    @State private var nowPlayingExpanded = false
    @State private var nowPlayingContentVisible = false
    @State private var nowPlayingVisible = true
    /// Whether this presentation animates the portrait at all. Frozen when it
    /// opens: a Reduce Motion change mid-flight must not restart the screen.
    @State private var nowPlayingMoves = true

    /// The window's safe-area insets, captured when the player opens.
    ///
    /// The overlay ignores the safe area so the portrait can bleed edge to
    /// edge, which zeroes the geometry proxy's insets. UIKit is the ground
    /// truth for the content frame underneath. Portrait-only, so the values
    /// stay valid for the life of the presentation.
    @State private var nowPlayingInsets = EdgeInsets()

    /// Cancels the delayed content fade if the player closes mid-open.
    @State private var nowPlayingReveal: Task<Void, Never>?

    /// Deliberately unhurried: the portrait takes about two-thirds of a second
    /// to fill the screen, and the player itself materialises over its last
    /// third. `openDuration` is the knob for the whole presentation — the
    /// reveal is timed against it, not alongside it, so nothing lags once the
    /// portrait settles.
    private static let openDuration: TimeInterval = 0.65
    private static let revealDelay: TimeInterval = 0.4
    private static let revealDuration: TimeInterval = 0.28
    private static let closeDuration: TimeInterval = 0.5
    private static let fadeDuration: TimeInterval = 0.2

    var body: some View {
        ZStack {
            tabView
                .opacity(env.tab == .settings ? 0 : 1)
                .allowsHitTesting(env.tab != .settings)
                .accessibilityHidden(env.tab == .settings)
            if settingsVisited || env.tab == .settings {
                settingsTab
                    .opacity(env.tab == .settings ? 1 : 0)
                    .allowsHitTesting(env.tab == .settings)
                    .accessibilityHidden(env.tab != .settings)
            }
        }
        .tint(Theme.accent)
        .task { @MainActor [weak env] in
            guard let env else { return }
            TouchMonitor.shared.install { env.noteInteraction() }
            env.noteInteraction()
        }
        // The overlay is the modal surface while it is up: the tabs behind it
        // must not be reachable by VoiceOver. Applied before `.overlay` so it
        // hides the tabs, not the player drawn on top.
        .accessibilityHidden(nowPlayingMounted)
        .overlay {
            if nowPlayingMounted {
                nowPlayingOverlay
            }
        }
        .onChange(of: env.cover) { _, cover in
            if cover == .nowPlaying {
                presentNowPlaying()
            } else {
                dismissNowPlaying()
            }
        }
        .onChange(of: env.tab) { _, tab in
            if tab == .settings {
                settingsVisited = true
            } else {
                lastListedTab = tab
            }
        }
        .onAppear {
            if env.tab == .settings {
                settingsVisited = true
            } else {
                lastListedTab = env.tab
            }
        }
    }

    // MARK: - Tab host

    /// Exactly five children: the system's five-tab limit stays in force, so
    /// no hidden "More" navigation controller is ever created.
    private var tabView: some View {
        TabView(selection: tabViewSelection) {
            listedTab(.home) { HomeView(env: env) }
            listedTab(.reciters) { RecitersView(env: env) }
            // The Mushaf always opens at the first surah in the canonical data.
            // A saved reading position is still recorded, but reopening the app
            // must never look as though the Quran begins at Al-Baqarah.
            listedTab(.mushaf) {
                MushafReaderView(
                    env: env,
                    chapter: env.loader.chapters.first?.id ?? 1,
                    chromeHidden: $env.chromeHidden
                )
            }
            listedTab(.podcasts) { PodcastListView(env: env) }
            listedTab(.quiz) { AyahQuizView(env: env) }
        }
    }

    /// Settings is hosted beside the `TabView`, not inside it, because a
    /// sixth child makes UIKit add its "More" menu to the last two tabs.
    private var settingsTab: some View {
        tabRoot(.settings, hidesBottomBar: env.chromeHidden || env.pillHidden) {
            SettingsView(env: env)
        }
    }

    /// `TabView` must always point at one of its own five tags. While Settings
    /// is showing, that is the last listed tab; its view stays mounted behind
    /// the settings layer and keeps its scroll and navigation state.
    private var tabViewSelection: Binding<AppEnvironment.Tab> {
        Binding(
            get: { env.tab == .settings ? lastListedTab : env.tab },
            set: { next in
                lastListedTab = next
                env.tab = next
            }
        )
    }

    private func listedTab<Root: View>(
        _ tab: AppEnvironment.Tab,
        @ViewBuilder root: () -> Root
    ) -> some View {
        tabRoot(tab, hidesBottomBar: env.chromeHidden || env.pillHidden, root: root)
            .tabItem { Label(tab.title, systemImage: tab.systemImage) }
            .tag(tab)
    }

    // MARK: - Now Playing presentation

    /// The portrait and the player, laid out in window coordinates.
    ///
    /// The portrait is the motion: it starts as the pill's 30pt circle and
    /// grows to the full screen. `NowPlayingView` is given the safe-area frame
    /// the old cover gave it, so its internal layout is untouched; the hero's
    /// vignette and the player sit on top of the portrait and fade in together
    /// once it has nearly filled the screen. Nothing here reaches the engine.
    private var nowPlayingOverlay: some View {
        GeometryReader { proxy in
            let screen = CGRect(origin: .zero, size: proxy.size)
            let safe = safeRect(in: screen)
            let target = nowPlayingExpanded
                ? screen
                : resolvedSource(in: screen)
            let corner = nowPlayingExpanded ? 0 : target.height / 2

            ZStack(alignment: .topLeading) {
                // Blocks the tabs from the first frame of the transition. A
                // clear shape rather than a tint: the bar must stay visible
                // while the portrait lifts out of it.
                Color.clear
                    .contentShape(Rectangle())

                // The blurred photograph the player sits on grows out of the
                // pill's frame to fill the screen.
                NowPlayingBackdrop(reciterID: env.engine.reciterID ?? 0)
                    .equatable()
                    .frame(width: target.width, height: target.height)
                    .clipShape(
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                    )
                    .position(x: target.midX, y: target.midY)

                // The player, clipped to the same growing shape. It starts
                // fading in only when the backdrop is nearly full, so the
                // mask never visibly crops a control.
                NowPlayingView(env: env, showsHero: false)
                    .frame(width: safe.width, height: safe.height)
                    .position(x: safe.midX, y: safe.midY)
                    .mask {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .frame(width: target.width, height: target.height)
                            .position(x: target.midX, y: target.midY)
                    }
                    .opacity(nowPlayingContentVisible ? 1 : 0)
                    // During the opening the player is invisible; taps must
                    // land on the blocker, not on unseen controls.
                    .allowsHitTesting(nowPlayingContentVisible)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .opacity(nowPlayingVisible ? 1 : 0)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            Task { @MainActor in
                // Let the collapsed frame render before expanding out of it.
                await Task.yield()
                animateIn()
            }
        }
    }

    private func safeRect(in screen: CGRect) -> CGRect {
        let width = max(screen.width - nowPlayingInsets.leading - nowPlayingInsets.trailing, 0)
        let height = max(screen.height - nowPlayingInsets.top - nowPlayingInsets.bottom, 0)
        return CGRect(
            x: screen.minX + nowPlayingInsets.leading,
            y: screen.minY + nowPlayingInsets.top,
            width: width,
            height: height
        )
    }

    /// Where the portrait starts. The pill publishes its thumbnail; the
    /// fallback only covers the defensive case where the player is opened
    /// before that first measurement lands, and sits where the pill is.
    private func resolvedSource(in screen: CGRect) -> CGRect {
        guard nowPlayingSource.width > 1, nowPlayingSource.height > 1 else {
            return CGRect(
                x: screen.midX - 15,
                y: screen.maxY - 120,
                width: 30,
                height: 30
            )
        }
        // The source is in window coordinates and the overlay fills the
        // window, so this offset is zero; being explicit keeps the two
        // coordinate spaces from drifting if the overlay is ever inset.
        return nowPlayingSource.offsetBy(
            dx: -screen.minX,
            dy: -screen.minY
        )
    }

    private func presentNowPlaying() {
        nowPlayingReveal?.cancel()

        guard !nowPlayingMounted else {
            // Reopened while the close was still shrinking. The close's
            // completion sees the cover is back and leaves the overlay up.
            if nowPlayingMoves {
                withAnimation(.smooth(duration: Self.openDuration * 0.5)) {
                    nowPlayingExpanded = true
                }
            } else {
                nowPlayingExpanded = true
                withAnimation(.easeOut(duration: Self.fadeDuration)) {
                    nowPlayingVisible = true
                }
            }
            withAnimation(.easeOut(duration: Self.fadeDuration)) {
                nowPlayingContentVisible = true
            }
            return
        }

        nowPlayingMoves = !UIAccessibility.isReduceMotionEnabled
        nowPlayingInsets = Self.windowInsets()
        nowPlayingExpanded = !nowPlayingMoves
        nowPlayingContentVisible = !nowPlayingMoves
        nowPlayingVisible = nowPlayingMoves
        nowPlayingMounted = true
        // The animation starts in the overlay's `onAppear`, after the
        // collapsed frame has been laid out.
    }

    private func animateIn() {
        guard env.cover == .nowPlaying, nowPlayingMounted else { return }

        guard nowPlayingMoves else {
            withAnimation(.easeOut(duration: Self.fadeDuration)) {
                nowPlayingVisible = true
            }
            return
        }

        withAnimation(.smooth(duration: Self.openDuration)) {
            nowPlayingExpanded = true
        } completion: {
            guard env.cover == .nowPlaying else { return }
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        scheduleReveal()
    }

    /// The player appears only after the portrait has nearly filled the
    /// screen. The delay is separate state on purpose: deriving opacity from
    /// the expansion would fade it in from the first frame, which is exactly
    /// when the player is still a thumbnail.
    private func scheduleReveal() {
        nowPlayingReveal?.cancel()
        nowPlayingReveal = Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: UInt64(Self.revealDelay * 1_000_000_000)
            )
            guard !Task.isCancelled, env.cover == .nowPlaying else { return }
            withAnimation(.easeOut(duration: Self.revealDuration)) {
                nowPlayingContentVisible = true
            }
        }
    }

    private func dismissNowPlaying() {
        guard nowPlayingMounted else { return }
        nowPlayingReveal?.cancel()
        nowPlayingReveal = nil

        guard nowPlayingMoves else {
            withAnimation(.easeInOut(duration: Self.fadeDuration)) {
                nowPlayingVisible = false
            } completion: {
                teardownNowPlaying()
            }
            return
        }

        withAnimation(.easeIn(duration: 0.16)) {
            nowPlayingContentVisible = false
        }
        withAnimation(.smooth(duration: Self.closeDuration)) {
            nowPlayingExpanded = false
        } completion: {
            teardownNowPlaying()
        }
    }

    /// Removes the overlay only if the player was not reopened while the close
    /// animation was still running.
    private func teardownNowPlaying() {
        guard env.cover == nil else { return }
        nowPlayingReveal?.cancel()
        nowPlayingReveal = nil
        nowPlayingMounted = false
        nowPlayingExpanded = false
        nowPlayingContentVisible = false
        nowPlayingVisible = true
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private static func windowInsets() -> EdgeInsets {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        guard let insets = window?.safeAreaInsets else { return EdgeInsets() }
        return EdgeInsets(
            top: insets.top,
            leading: insets.left,
            bottom: insets.bottom,
            trailing: insets.right
        )
    }

    // MARK: - Tabs

    private func tabRoot<Root: View>(
        _ tab: AppEnvironment.Tab,
        hidesBottomBar: Bool = false,
        @ViewBuilder root: () -> Root
    ) -> some View {
        NavigationStack(path: pathBinding(tab)) {
            root()
                // The custom chevron on ReciterDetail hides the bar, which
                // otherwise switches the system's swipe-back gesture off.
                .background(EdgeSwipeBackAnchor())
                .navigationDestination(for: Route.self) { route in
                    Group {
                        switch route {
                        case .reciterDetail(let id):
                            ReciterDetailView(env: env, reciterID: id)
                        case .allSurahs:
                            AllSurahsView(env: env)
                        case .activity:
                            ActivityView(env: env)
                        }
                    }
                    .background(EdgeSwipeBackAnchor())
                }
        }
        // A second tap on the pill's current destination empties this stack's
        // path, which is what pops it back to its root.
        .onChange(of: env.tabPopRequests[tab] ?? 0) { _, _ in
            guard !(paths[tab]?.isEmpty ?? true) else { return }
            paths[tab] = NavigationPath()
        }
        // Applies to the whole stack, not just its root, so a pushed detail
        // screen cannot bring the system bar back underneath the pill.
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !hidesBottomBar {
                UnifiedControlPill(
                    env: env,
                    onThumbnailFrameChange: { frame in
                        // Hidden layers stay laid out; only the visible tab
                        // gets to describe where Now Playing grows from.
                        guard env.tab == tab else { return }
                        nowPlayingSource = frame
                    }
                )
                .padding(.horizontal, Theme.spacingScreen)
                .padding(.bottom, Theme.spacingSm)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.45), value: hidesBottomBar)
    }

    private func pathBinding(_ tab: AppEnvironment.Tab) -> Binding<NavigationPath> {
        Binding(
            get: { paths[tab] ?? NavigationPath() },
            set: { paths[tab] = $0 }
        )
    }
}
