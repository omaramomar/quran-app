import QuranCore
import SwiftUI

/// The app's only bottom chrome: the now-playing strip and the four tabs on
/// **one** glass surface.
///
/// The strip is the same component — same 34pt portrait, same 44pt disc, same
/// 15/13pt type, same 2pt progress hairline — in the same order and at the
/// same paddings it has always had. What changed is what sits under it: the
/// system tab bar is gone, so the bar is anchored to the bottom edge instead
/// of floating above a second bar.
///
/// When nothing is loaded the strip is absent and the bar is just the tabs,
/// so the home indicator never has an empty shelf above it. The strip is also
/// the transport everywhere in the app: there is no second mini-player on any
/// screen.
struct BottomBarView: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        VStack(spacing: 0) {
            if env.engine.isLoaded {
                NowPlayingStrip(env: env)
            }
            TabStrip(env: env)
        }
        .background(barBackground)
    }

    private var barBackground: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Rectangle().fill(Theme.bgCard)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
        // The bar's content sits above the home indicator; only the material
        // continues behind it, so the black screen never shows a notch of
        // unblurred background under the bar.
        .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - Now-playing strip

/// The bar the app has always had, unchanged: pressing the left half opens
/// Now Playing, the disc toggles playback, and the 2pt line is progress.
private struct NowPlayingStrip: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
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
                    diameter: 44,
                    emphasized: true,
                    label: env.engine.isPlaying ? "Pause" : "Play"
                ) {
                    env.engine.togglePlayPause()
                }
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.vertical, Theme.spacingSm)

            progress
        }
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
}

// MARK: - Tabs

private struct TabStrip: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppEnvironment.Tab.allCases) { tab in
                button(for: tab)
            }
        }
        .padding(.horizontal, Theme.spacingSm)
        .animation(.easeOut(duration: 0.15), value: env.tab)
    }

    private func button(for tab: AppEnvironment.Tab) -> some View {
        let isSelected = env.tab == tab
        return Button {
            env.tab = tab
        } label: {
            VStack(spacing: 2) {
                Image(systemName: tab.systemImage)
                    .font(Theme.tabIcon)
                    .frame(height: 22)
                Text(tab.title)
                    .font(Theme.tabLabel)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: Theme.tabRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : AccessibilityTraits())
    }
}
