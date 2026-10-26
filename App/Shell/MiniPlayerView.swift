import QuranCore
import SwiftUI

/// The persistent mini-player (spec §4 "Global mini-player", §8).
///
/// Attached by `RootView` as a `safeAreaInset`, so it floats above the system
/// tab bar and insets scroll content on every screen it appears on.
///
/// It is deliberately **not** shown on Now Playing: that screen already owns
/// the transport at the bottom, and a second play/pause there would be a
/// duplicate control rather than a convenience. Everywhere else — including
/// Synced Text when it lands — it is the only always-available control.
struct MiniPlayerView: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        if env.engine.isLoaded {
            bar
        }
    }

    private var bar: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.spacingMd) {
                Button {
                    env.openNowPlaying()
                } label: {
                    HStack(spacing: Theme.spacingMd) {
                        thumbnail
                        VStack(alignment: .leading, spacing: 1) {
                            Text(env.engine.currentSurah?.nameSimple ?? "")
                                .font(Theme.cardTitle)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text(env.engine.currentReciter?.displayName ?? "")
                                .font(Theme.cardSubtitle)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens Now Playing")

                CircleControl(
                    systemImage: env.engine.isPlaying ? "pause.fill" : "play.fill",
                    // 44, not 40: this is a standalone control rather than part
                    // of a larger tappable row, so the disc *is* the target and
                    // the project's 44pt minimum applies to it directly.
                    diameter: 44,
                    emphasized: true,
                    label: env.engine.isPlaying ? "Pause" : "Play"
                ) {
                    env.engine.togglePlayPause()
                }
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.vertical, Theme.spacingSm)

            // Spec §8: flush with the bottom edge of the bar, which is the
            // lowest edge available to it — the mini-player floats above the
            // system tab bar rather than covering it.
            progress
        }
        .background(background)
        // Lower the bar toward the bottom edge.
        .offset(y: 8)
    }

    private var thumbnail: some View {
        HeroImage(reciterID: env.engine.reciterID ?? 0)
            .frame(width: 34, height: 34)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private var progress: some View {
        GeometryReader { proxy in
            let width = proxy.size.width * CGFloat(env.engine.progress)
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.trackRemaining)
                Rectangle().fill(Theme.accent).frame(width: width)
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    private var background: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Rectangle().fill(Theme.bgCard)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }
}
