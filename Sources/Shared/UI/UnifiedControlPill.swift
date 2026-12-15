import QuranCore
import SwiftUI
import UIKit

/// The app's only bottom chrome.
///
/// Collapsed: a standalone circular Home control and the long player pill.
/// Expanded: the same Home control, the player as a compact circle, and the
/// long navigation pill carrying the other destinations.
///
/// All three surfaces live in one `GlassEffectContainer` and carry stable
/// glass identities, so iOS 26 morphs the player between capsule and circle
/// and materialises the navigation surface instead of crossfading two bars.
/// Every tap action is the one the app already had.
struct UnifiedControlPill: View {
    @ObservedObject var env: AppEnvironment
    var showsNavigation = true
    var onThumbnailFrameChange: ((CGRect) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glassNamespace
    @State private var expanded = false

    private static let selectionFeedback = UISelectionFeedbackGenerator()
    private static let transportFeedback = UIImpactFeedbackGenerator(style: .light)

    private var engine: PlaybackEngine { env.engine }

    /// One unhurried, system-style transition for the whole swap. The glass
    /// identities do the morph; this only times the state change.
    private var barAnimation: Animation? {
        reduceMotion ? nil : .smooth(duration: 1.2, extraBounce: 0.08)
    }

    var body: some View {
        Group {
            if showsNavigation || engine.isLoaded {
                if #available(iOS 26, *) {
                    GlassEffectContainer(spacing: Theme.spacingMd) {
                        bar
                    }
                } else {
                    bar
                }
            }
        }
        .onAppear {
            Self.selectionFeedback.prepare()
            Self.transportFeedback.prepare()
        }
        // Drive the layout/identity change as well as the button action.
        // Without this the surfaces snap even though withAnimation is used.
        .animation(barAnimation, value: expanded)
    }

    /// Exactly two surfaces, always. The leading circle and the long pill
    /// swap contents: Home + player when collapsed, player + navigation when
    /// expanded. No third surface and no duplicate Home circle.
    @ViewBuilder
    private var bar: some View {
        HStack(spacing: Theme.spacingMd) {
            if showsNavigation {
                if expanded { compactPlayer } else { homeControl }
                if expanded { navigationPill } else { playerPill }
            } else {
                playerPill
            }
        }
        .padding(.horizontal, showsNavigation ? Theme.spacingXs : 0)
        .animation(barAnimation, value: expanded)
    }

    // MARK: - Home

    private var homeControl: some View {
        Button {
            Self.selectionFeedback.selectionChanged()
            withAnimation(barAnimation) {
                expanded.toggle()
            }
        } label: {
            Image(systemName: AppEnvironment.Tab.home.systemImage)
                .font(.system(size: Theme.navIconSize, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: Theme.controlDiameter, height: Theme.controlDiameter)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .barGlass(
            id: "navigation",
            shape: AnyShape(Circle()),
            namespace: glassNamespace,
            transition: .matchedGeometry,
            tint: env.tab == .home ? .blue : nil
        )
        .accessibilityLabel(expanded ? "Collapse navigation" : "Expand navigation")
        .accessibilityHint("Switches between the player and navigation bars")
    }

    // MARK: - Player (long, collapsed)

    private var playerPill: some View {
        HStack(spacing: 0) {
            Button {
                env.openNowPlaying()
            } label: {
                HStack(spacing: Theme.spacingSm) {
                    thumbnail
                    playerTitle
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(nowPlayingLabel)
            .accessibilityHint("Opens Now Playing")

            playControl
        }
        .frame(height: Theme.controlPillPlayerHeight)
        .padding(.horizontal, Theme.spacingSm)
        .overlay(alignment: .bottom) { playbackProgress }
        .barGlass(
            id: "player",
            shape: AnyShape(Capsule()),
            namespace: glassNamespace,
            transition: .matchedGeometry
        )
        .contentShape(Capsule())
        .onTapGesture(count: 2) {
            guard showsNavigation else { return }
            withAnimation(barAnimation) {
                expanded.toggle()
            }
        }
        .accessibilityHint("Double tap to expand navigation")
    }

    private var playerTitle: some View {
        Group {
            if engine.isLoaded {
                Text(engine.currentSurah?.nameSimple ?? "")
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.opacity)
            } else {
                Text("Not Playing")
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Player (compact, expanded)

    private var compactPlayer: some View {
        Button {
            withAnimation(barAnimation) {
                expanded = false
            }
        } label: {
            Group {
                if engine.isLoaded {
                    HeroImage(reciterID: engine.reciterID ?? 0)
                        .frame(width: Theme.controlDiameter - 8, height: Theme.controlDiameter - 8)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: Theme.navIconSize, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: Theme.controlDiameter, height: Theme.controlDiameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .barGlass(
            id: "player",
            shape: AnyShape(Circle()),
            namespace: glassNamespace,
            transition: .matchedGeometry
        )
        .accessibilityLabel("Player, collapse navigation")
        .accessibilityHint("Returns to the long player pill")
    }

    // MARK: - Navigation (long, expanded)

    private var navigationPill: some View {
        let tabs = trailingTabs
        let selected = max(0, tabs.firstIndex(of: env.tab) ?? 0)
        let centreOffset = CGFloat(selected - (tabs.count - 1) / 2)
            * Theme.controlDiameter

        return ZStack {
            // The bar itself stays untinted: the selected item carries the
            // colour, the way the system tab bar does.
            Capsule()
                .barGlass(
                    id: "navigation",
                    shape: AnyShape(Capsule()),
                    namespace: glassNamespace,
                    transition: .matchedGeometry
                )

            selectedTabGlass
                .frame(
                    width: Theme.controlDiameter,
                    height: Theme.controlPillPlayerHeight - 10
                )
                .offset(x: centreOffset)
                .animation(barAnimation, value: env.tab)

            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    navigationItem(tab)
                }
            }
        }
        .frame(height: Theme.controlPillPlayerHeight)
        .padding(.horizontal, Theme.spacingXs)
    }

    /// A tinted Liquid Glass shape behind the active destination. Its glass
    /// identity is constant, so switching tabs moves the same glow rather
    /// than fading one out and another in.
    @ViewBuilder
    private var selectedTabGlass: some View {
        if #available(iOS 26, *) {
            Capsule()
                .glassEffect(Glass.regular.tint(.blue), in: Capsule())
                .glassEffectID("selectedTab", in: glassNamespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            Capsule().fill(Color.blue.opacity(0.18))
        }
    }

    /// The expanded bar carries every destination, including Home, because
    /// the circular Home control is now the expand/collapse trigger.
    private var trailingTabs: [AppEnvironment.Tab] {
        AppEnvironment.Tab.allCases
    }

    private func navigationItem(_ tab: AppEnvironment.Tab) -> some View {
        let isSelected = env.tab == tab
        return Button {
            guard !isSelected else { return }
            Self.selectionFeedback.selectionChanged()
            env.tab = tab
        } label: {
            Image(systemName: tab.systemImage)
                .font(.system(size: Theme.navIconSize, weight: .medium))
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: Theme.controlDiameter, height: Theme.controlPillPlayerHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : AccessibilityTraits())
    }

    // MARK: - Player details

    private var thumbnail: some View {
        HeroImage(reciterID: engine.reciterID ?? 0)
            .frame(width: 34, height: 34)
            .clipShape(Circle())
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                onThumbnailFrameChange?(frame)
            }
    }

    private var playControl: some View {
        CircleControl(
            systemImage: engine.isPlaying ? "pause.fill" : "play.fill",
            diameter: 44,
            emphasized: true,
            isBusy: engine.isBuffering,
            usesGlass: false,
            showsDisc: false,
            glyphSize: 22,
            usesNativeInteraction: true,
            label: engine.isPlaying || engine.isBuffering ? "Pause" : "Play"
        ) {
            Self.transportFeedback.impactOccurred(intensity: 0.7)
            engine.togglePlayPause()
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: engine.isPlaying)
    }

    private var playbackProgress: some View {
        GeometryReader { proxy in
            let width = proxy.size.width * CGFloat(engine.progress)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.trackRemaining.opacity(0.5))
                Capsule().fill(Theme.accent).frame(width: width)
            }
        }
        .frame(height: Theme.scrubberRemaining)
        .padding(.horizontal, Theme.spacingScreen)
        .padding(.bottom, Theme.spacingXs)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var nowPlayingLabel: String {
        let surah = engine.currentSurah?.nameSimple ?? ""
        let reciter = engine.currentReciter?.displayName ?? ""
        return reciter.isEmpty ? "Now playing: \(surah)" : "Now playing: \(surah), \(reciter)"
    }
}

// MARK: - Native glass

private extension View {
    /// Apple's genuine Liquid Glass on iOS 26, with a stable identity so the
    /// same surface can morph between its collapsed and expanded shapes.
    /// Older systems keep a reasonable material fallback.
    @ViewBuilder
    func barGlass(
        id: String,
        shape: AnyShape,
        namespace: Namespace.ID,
        transition: BarGlassTransition,
        tint: Color? = nil
    ) -> some View {
        if #available(iOS 26, *) {
            let systemTransition: GlassEffectTransition = {
                switch transition {
                case .identity: return .identity
                case .matchedGeometry: return .matchedGeometry
                case .materialize: return .materialize
                }
            }()
            let glass = Glass.regular.interactive().tint(tint)
            AnyView(
                self
                    .glassEffect(glass, in: shape)
                    .glassEffectID(id, in: namespace)
                    .glassEffectTransition(systemTransition)
            )
        } else {
            AnyView(self.background(shape.fill(.ultraThinMaterial)))
        }
    }
}

private enum BarGlassTransition {
    case identity, matchedGeometry, materialize
}
