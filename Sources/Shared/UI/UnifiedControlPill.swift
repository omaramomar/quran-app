import QuranCore
import SwiftUI
import UIKit

/// The app's only bottom chrome: **one** Liquid Glass surface that carries the
/// player and the four destinations in a single horizontal run.
///
/// The order is the one the design calls for, left to right:
///
///     Home | now playing + play/pause | Reciters | Mushaf | Settings
///
/// The player is a region *inside* that run, not a bar above it: one glass
/// surface, one silhouette, one specular rim. There is deliberately no divider
/// between the player and the destinations — separation is carried by spacing
/// and type, which is what keeps this reading as navigation rather than as two
/// stacked controls.
///
/// The surface is `pillGlass()`: the system's frosted Liquid Glass with the
/// v27 specular rim, and no tint film over it. A `GlassCard` would put the
/// 72% `bgCard` tint in front of the glass and flatten it back into a dark
/// rounded rectangle; that is the one thing this component must not be.
///
/// A `safeAreaInset` on the tab's stack, not an overlay: one call both floats
/// it above the home indicator and insets the scroll content behind it, so no
/// screen needs to know the pill exists.
///
/// `showsNavigation` is false in `ReadingView`, which lives inside the Now
/// Playing cover: switching tabs from under a full-screen cover would navigate
/// a screen the user cannot see, so that screen gets the player region only,
/// in the same glass.
struct UnifiedControlPill: View {
    @ObservedObject var env: AppEnvironment
    var showsNavigation = true
    /// Called with the artwork's frame in window coordinates. `RootView` uses
    /// it as the origin of the Now Playing expansion, so the player grows out
    /// of the exact thumbnail the user touched. `nil` in `ReadingView`, where
    /// the player is already on screen.
    var onThumbnailFrameChange: ((CGRect) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One generator for the bar's lifetime. Creating one per tap means the
    /// first haptic of a session arrives late, because a fresh generator is
    /// not prepared; the system bar's selection tick never had that delay.
    private static let selectionFeedback = UISelectionFeedbackGenerator()

    /// A light tap under play/pause, the one control in the bar that changes
    /// the audio rather than the screen. Light, not medium: on the smallest
    /// supported phone this button is pressed often, and feedback that lands
    /// once is enough.
    private static let transportFeedback = UIImpactFeedbackGenerator(style: .light)

    private var engine: PlaybackEngine { env.engine }

    var body: some View {
        if showsNavigation || engine.isLoaded {
            pill
        }
    }

    private var pill: some View {
        HStack(spacing: 0) {
            if showsNavigation {
                navigationItem(.home)
            }

            playerRegion

            if showsNavigation {
                navigationItem(.reciters)
                ForEach(trailingTabs) { tab in
                    navigationItem(tab)
                }
            }
        }
        .padding(.horizontal, Theme.spacingXs)
        .padding(.vertical, Theme.spacingXs)
        // The original pill's glass, restored verbatim from `256caef`: the
        // system's frosted Liquid Glass, with no tint film laid over it. The
        // old `GlassCard` put `bgCard` at 72% on top of the material, which
        // covered the very refraction and edge definition the glass is for;
        // that is what read as a generic black rounded rectangle.
        .pillGlass()
        // Specular rim: brighter on top, fading to the bottom — the signature
        // edge of Apple's Liquid Glass. Drawn *outside* the glass effect so it
        // sits on the material rather than being dimmed by it.
        .overlay {
            RoundedRectangle(cornerRadius: Theme.controlPillRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Theme.glassRimTop, Theme.glassRimBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: Theme.glassRimWidth
                )
                // Decoration only: the rim must never intercept a tap meant
                // for a destination at the pill's edge.
                .allowsHitTesting(false)
        }
        // The progress meter keeps its original place — inside the pill, along
        // the bottom edge, inset so it never crosses the curve. It is not a
        // divider between regions; it belongs to the player and sits below all
        // of them.
        .overlay(alignment: .bottom) {
            if engine.isLoaded { playbackProgress }
        }
        // Both generators are static, so first access is the first tap; this
        // warms them when the bar appears instead of on that tap, which is the
        // latency the static instances exist to avoid.
        .onAppear {
            Self.selectionFeedback.prepare()
            Self.transportFeedback.prepare()
        }
    }

    // MARK: - The player region (between Home and Reciters)

    /// Always occupies the slot: with no track it shows an honest inactive
    /// state instead of vanishing, which would re-flow the destinations under
    /// the user's finger the moment playback started.
    @ViewBuilder
    private var playerRegion: some View {
        if engine.isLoaded {
            activePlayer
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
        } else {
            Text("Not playing")
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                // Centred on the same axis the surah title occupies when a
                // track is loaded, so the slot does not jump between states.
                .frame(maxWidth: .infinity)
                .frame(height: Theme.controlPillPlayerHeight)
        }
    }

    private var activePlayer: some View {
        HStack(spacing: 0) {
            // The whole track block opens Now Playing; play/pause is a
            // sibling, not a child, so neither gesture can steal the other.
            Button {
                env.openNowPlaying()
            } label: {
                HStack(spacing: 0) {
                    thumbnail
                        .padding(.leading, Theme.spacingSm)
                        // One transport width, used as the chrome slot on
                        // *both* sides of the title: the portrait on the left,
                        // the play target on the right. Equal slots are what
                        // put the title's centre on the region's centre —
                        // neither the portrait's size nor the glyph's can move
                        // it, because neither is part of the title's frame.
                        .frame(
                            width: Theme.controlDiameter,
                            alignment: .leading
                        )

                    // One line, title only. The reciter name now lives in the
                    // lock-screen metadata instead: the bar communicates the
                    // recording through artwork and title so the title can
                    // own the middle of the pill.
                    Text(engine.currentSurah?.nameSimple ?? "")
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // Exchanges with a short fade on a track change. The
                        // animation is keyed to chapter/reciter, not to
                        // progress, so the 4 Hz position ticks never touch it.
                        .contentTransition(.opacity)
                        .frame(maxWidth: .infinity)
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: 0.22),
                            value: engine.chapter
                        )
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: 0.22),
                            value: engine.reciterID
                        )
                }
                // Fill the row before shaping the hit area: a single line is
                // ~18pt tall, and a content shape drawn there would leave the
                // top and bottom of the 48pt slot dead to taps.
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            // `.plain` gave no pressed state at all, which is a large part of
            // why the bar felt like a static label. This scales the content,
            // never the hit area or the pill.
            .buttonStyle(PressablePillStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(nowPlayingLabel)
            .accessibilityHint("Opens Now Playing")

            CircleControl(
                systemImage: engine.isPlaying ? "pause.fill" : "play.fill",
                // 44, not 40: the touch target *is* the control now, and the
                // project's 44pt minimum applies to it directly. The target is
                // transparent — no disc, no lens, no ring.
                diameter: 44,
                emphasized: true,
                isBusy: engine.isBuffering,
                usesGlass: false,
                showsDisc: false,
                // A bare glyph needs a little more size than a disc's to
                // carry the same weight at the same hit-area size.
                glyphSize: 22,
                label: engine.isPlaying || engine.isBuffering ? "Pause" : "Play"
            ) {
                // One light tap per press, on the user's action only: playback
                // state can also change from the lock screen or a finished
                // surah, and those must stay silent.
                Self.transportFeedback.impactOccurred(intensity: 0.7)
                engine.togglePlayPause()
            }
            // Drives the native symbol replace inside the control, keyed to
            // the audible state so the swap starts on the tap rather than on
            // the buffer flag. Buffering is a spinner, not a symbol, so that
            // edge is a plain replacement. nil under Reduce Motion.
            .animation(
                reduceMotion ? nil : .snappy(duration: 0.18),
                value: engine.isPlaying
            )
        }
        .frame(height: Theme.controlPillPlayerHeight)
    }

    private var nowPlayingLabel: String {
        let surah = engine.currentSurah?.nameSimple ?? ""
        let reciter = engine.currentReciter?.displayName ?? ""
        return reciter.isEmpty ? "Now playing: \(surah)" : "Now playing: \(surah), \(reciter)"
    }

    /// 34, up from 30: the portrait is the player's only visual identity now
    /// that the reciter name is gone, so it carries a little more presence —
    /// but it stays inside its 44pt reserve, so it can never crowd the title.
    /// This is still the exact frame the Now Playing expansion starts from.
    private var thumbnail: some View {
        HeroImage(reciterID: engine.reciterID ?? 0)
            .frame(width: 34, height: 34)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
            // Window coordinates, so `RootView` can place the growing
            // portrait without knowing where inside the pill this sits.
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                onThumbnailFrameChange?(frame)
            }
    }

    /// The original v27 meter: two 2pt capsules, accent over grey, inset 16pt
    /// from the pill's ends and 4pt from its bottom edge so the line never
    /// crosses the capsule's bottom curve.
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

    // MARK: - Destinations

    /// Everything after Reciters, in the order the tab enum declares. Derived
    /// rather than hardcoded so a destination added later still lands in the
    /// pill instead of silently disappearing.
    private var trailingTabs: [AppEnvironment.Tab] {
        AppEnvironment.Tab.allCases.filter { $0 != .home && $0 != .reciters }
    }

    private func navigationItem(_ tab: AppEnvironment.Tab) -> some View {
        let isSelected = env.tab == tab
        return Button {
            guard !isSelected else { return }
            // The system bar's selection haptic, which a custom bar drops by
            // default. Feedback lives on the tap, not on the state change, so
            // a programmatic tab switch never buzzes.
            Self.selectionFeedback.selectionChanged()
            env.tab = tab
        } label: {
            Image(systemName: tab.systemImage)
                .font(.system(size: Theme.navIconSize, weight: .medium))
                // White versus secondary grey is the whole selected
                // treatment, exactly as the system bar did here: both states
                // already use the filled symbol, so a second icon set would be
                // a second language.
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                // The old bar swapped white/grey instantly. An 0.18s fade is
                // the selection transition: the previous destination dims
                // while the new one brightens, nothing moves, nothing reflows.
                .animation(.easeOut(duration: 0.18), value: isSelected)
                // Icons only: the text labels are gone, so the glyph is
                // centred in the whole 46×48 destination. `accessibilityLabel`
                // below still names it, so nothing is lost to VoiceOver.
                .frame(
                    width: Theme.navItemWidth,
                    height: Theme.controlPillPlayerHeight
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressablePillStyle())
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : AccessibilityTraits())
    }
}

// MARK: - Glass

private extension View {
    /// The bottom pill's Liquid Glass surface, restored from `256caef`
    /// (`fix(pill): frosted Liquid Glass + specular rim`), the implementation
    /// that shipped in v27.
    ///
    /// `.regular` is the adaptive, frosted variant the system tab bar and
    /// Control Center use: it diffuses the content scrolling behind it instead
    /// of staying fully clear. `.clear` was tried and read as "not glass" on
    /// this app's dark backdrop.
    ///
    /// Deliberately **no tint layer on top**: a `Theme.bgCard` film at 72%
    /// covers the material's refraction, rim and backdrop blending, which is
    /// exactly what turned the previous pill into a generic dark rectangle.
    /// The pill's tone now comes from the glass itself, as it did in v27.
    ///
    /// iOS 17–25 has no Liquid Glass API, so it gets the frosted
    /// `ultraThinMaterial` capsule v27 shipped as its fallback. The specular
    /// rim is applied by the caller so both paths get it.
    @ViewBuilder
    func pillGlass() -> some View {
        if #available(iOS 26, *) {
            glassEffect(
                .regular,
                in: RoundedRectangle(
                    cornerRadius: Theme.controlPillRadius,
                    style: .continuous
                )
            )
        } else {
            background(
                RoundedRectangle(
                    cornerRadius: Theme.controlPillRadius,
                    style: .continuous
                )
                .fill(.ultraThinMaterial)
            )
        }
    }
}

// MARK: - Interaction

/// Press feedback for the pill's regions.
///
/// `.plain` gave no acknowledgement at all, which is most of why the bar read
/// as a picture of a navigation control rather than one. The label scales to
/// 0.97 and drops to 82% while held: immediate on touch-down, then a short
/// spring on release so it settles instead of stopping dead. 0.86 damping has
/// no visible overshoot at 3%, so this reads as weight, not bounce.
/// `scaleEffect` is a transform, so layout, the destination widths and the
/// pill's own frame never change; only the drawn frame shrinks, and with it the
/// hit area by 3% while the press is held.
///
/// With Reduce Motion on, the scale is skipped and only the opacity responds,
/// so the control still answers the finger without moving.
private struct PressablePillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                configuration.isPressed && !UIAccessibility.isReduceMotionEnabled ? 0.97 : 1
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(
                UIAccessibility.isReduceMotionEnabled
                    ? .easeOut(duration: 0.12)
                    : .spring(response: 0.26, dampingFraction: 0.86),
                value: configuration.isPressed
            )
    }
}
