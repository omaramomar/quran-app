import QuranCore
import SwiftUI

/// Reciter detail (spec §4): a full-bleed hero, the `Full Mushaf` pill built
/// from this reciter's real totals, and the numbered surah list — every row
/// playable, every row with its own download menu.
///
/// The navigation bar is hidden because the hero runs edge to edge; the
/// translucent chevron replaces the system back button. That also removes
/// the interactive swipe-back gesture, which is why the chevron is a fixed
/// overlay rather than part of the hero: it stays reachable after scrolling.
struct ReciterDetailView: View {
    @ObservedObject var env: AppEnvironment
    let reciterID: Int

    @Environment(\.dismiss) private var dismiss

    private var reciter: Reciter? { env.loader.reciter(reciterID) }

    /// One map, read by the pill's `n/114`, the trailing durations, and the
    /// download menus — the loader caches it, so asking repeatedly is free.
    private var durations: [Int: Int] { env.loader.durationsMsByChapter(reciter: reciterID) }

    private var chapters: [Surah] { env.loader.chapters }

    var body: some View {
        ScrollView {
            if let reciter {
                detail(reciter)
            } else {
                // Unreachable through the grid (routes are built from the
                // loader), but a missing id must degrade visibly rather
                // than render a blank hero.
                EmptyStateView(
                    systemImage: "person.crop.circle.badge.questionmark",
                    title: "Reciter not found",
                    message: "This reciter is not part of the bundled data."
                )
                .padding(.top, Theme.spacingSection)
            }
        }
        .hideChromeOnScroll(env: env)
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) {
            CircleControl(systemImage: "chevron.left", label: "Back") {
                dismiss()
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSm)
        }
    }

    // MARK: - Detail

    private func detail(_ reciter: Reciter) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacingMd) {
            hero(reciter)
            statsCard()
            SectionLabel(text: "Surahs")
                .padding(.horizontal, Theme.spacingScreen)
            surahList
        }
        .padding(.bottom, Theme.spacingSection)
    }

    /// The photo runs full width and the name sits on the fade, which is the
    /// only way white type stays readable over an arbitrary portrait (or
    /// over the gradient fallback when no photo ships). The fade lands on
    /// the screen's own background so there is no seam below the hero.
    private func hero(_ reciter: Reciter) -> some View {
        Group {
            if reciterID == 97 {
                // The supplied 4:5 photograph: full width, uncropped, at its
                // own natural height so the bold title sits over the photo
                // exactly as in the reference, not squeezed into a short box.
                ZStack(alignment: .bottomLeading) {
                    HeroImage(
                        reciterID: reciterID,
                        prefersHeroAsset: true,
                        originalAspect: true
                    )
                    .frame(maxWidth: .infinity)

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: Theme.bgPrimary.opacity(0.12), location: 0.55),
                            .init(color: Theme.bgPrimary.opacity(0.92), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)

                    Text("Al Sheikh Yasser\nAl-dosari")
                        .font(Theme.heroTitleLarge)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.55), radius: 6, y: 2)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, Theme.spacingScreen)
                        .padding(.bottom, Theme.spacingSection)
                }
            } else {
                ZStack(alignment: .bottomLeading) {
                    ZStack {
                        HeroImage(reciterID: reciterID, prefersHeroAsset: true)
                            .blur(radius: 24)
                            .scaleEffect(1.25)
                        HeroImage(
                            reciterID: reciterID,
                            prefersHeroAsset: true,
                            fitInside: true
                        )
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
                    .heroDissolve(horizontal: 0.12, vertical: 0.10)

                    LinearGradient(
                        colors: [Theme.bgPrimary.opacity(0), Theme.bgPrimary],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    Text(reciter.displayName)
                        .font(Theme.heroTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, Theme.spacingScreen)
                        .padding(.bottom, Theme.spacingMd)
                }
                .frame(height: 280)
            }
        }
    }

    private func statsCard() -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.spacingMd) {
                Text(pillText)
                    .font(Theme.surahMeta)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, Theme.pillInset)
                    .padding(.vertical, Theme.spacingSm)
                    .background(Capsule(style: .continuous).fill(Theme.pillBackground))

                HStack(spacing: Theme.spacingMd) {
                    favoriteControl
                    if let firstChapter = env.loader.chapterIDs.first {
                        startControl(firstChapter)
                    }
                    downloadControl
                }
            }
        }
        .padding(.horizontal, Theme.spacingScreen)
    }

    /// `Full Mushaf • {total} • {n}/114` — the total is this reciter's own
    /// sum and `n` counts the surahs that actually have timings, so a
    /// partially-covered reciter reports its shortfall instead of a
    /// confident 114.
    private var pillText: String {
        let total = TimeFormat.clock(ms: env.loader.totalDurationMs(reciter: reciterID))
        return "Full Mushaf • \(total) • \(durations.count)/\(chapters.count)"
    }

    private var favoriteControl: some View {
        let isFavorite = env.isFavorite(reciter: reciterID)
        return CircleControl(
            systemImage: isFavorite ? "heart.fill" : "heart",
            active: isFavorite,
            label: isFavorite ? "Remove from favorites" : "Add to favorites"
        ) {
            env.toggleFavorite(reciter: reciterID)
        }
    }

    private func startControl(_ firstChapter: Int) -> some View {
        Button {
            env.play(chapter: firstChapter, reciter: reciterID)
        } label: {
            HStack(spacing: Theme.spacingSm) {
                Image(systemName: "play.fill")
                Text("Start")
                    .font(Theme.cardTitle)
            }
            .foregroundStyle(Theme.bgPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.controlDiameter)
            .background(Capsule(style: .continuous).fill(Theme.accent))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PressableCircleStyle())
        .accessibilityLabel("Start")
        .accessibilityHint("Plays the first surah with this reciter")
    }

    /// The third slot is the "Download all" control. One tap is safe
    /// because `DownloadManager.enqueueAll` no longer starts a transfer
    /// per call: missing surahs wait in a queue that feeds at most three
    /// concurrent downloads. The slot morphs with the batch — idle
    /// button, then progress with a stop target, then a plain report
    /// once every surah is on disk.
    @ViewBuilder
    private var downloadControl: some View {
        let downloaded = env.downloads.downloadedChapters(reciter: reciterID).count
        let total = chapters.count
        let active = env.downloads.activeCount(reciter: reciterID)

        if active > 0 {
            Button {
                env.downloads.cancelAll(reciter: reciterID)
            } label: {
                HStack(spacing: Theme.spacingXs) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("\(downloaded)/\(total)")
                        .monospacedDigit()
                }
                .font(Theme.timestamp)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop downloading. \(downloaded) of \(total) surahs downloaded")
            .accessibilityHint("Cancels the remaining queued surahs")
        } else if downloaded >= total {
            Text("Downloaded \(downloaded)/\(total)")
                .font(Theme.timestamp)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Downloaded \(downloaded) of \(total) surahs")
        } else {
            Button {
                env.downloads.enqueueAll(reciter: reciterID)
            } label: {
                HStack(spacing: Theme.spacingXs) {
                    Image(systemName: "arrow.down.circle")
                    Text("All")
                        .font(Theme.cardTitle)
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download all \(total - downloaded) remaining surahs")
            .accessibilityHint("Downloads run in the background, a few at a time")
        }
    }

    // MARK: - Surah list

    private var surahList: some View {
        LazyVStack(spacing: 0) {
            ForEach(chapters, id: \.id) { surah in
                row(surah)
                if surah.id != chapters.last?.id {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                }
            }
        }
        .padding(.horizontal, Theme.spacingScreen)
    }

    /// Tapping anywhere on the row plays it for *this* reciter (not the
    /// active one); the menu is a sibling rather than a child so the two
    /// hit targets can never swallow each other.
    private func row(_ surah: Surah) -> some View {
        HStack(spacing: Theme.spacingSm) {
            Button {
                env.play(chapter: surah.id, reciter: reciterID)
            } label: {
                HStack(spacing: Theme.spacingMd) {
                    Text("\(surah.id)")
                        .font(Theme.timestamp)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 24, alignment: .leading)

                    VStack(alignment: .leading, spacing: Theme.spacingXs) {
                        Text(surah.nameSimple)
                            .font(Theme.surahName)
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(surah.versesCount) verses")
                            .font(Theme.surahMeta)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Spacer(minLength: Theme.spacingSm)

                    // A surah with no timing map has no duration to show;
                    // inventing "0:00" would look like a zero-length file.
                    if let ms = durations[surah.id] {
                        Text(TimeFormat.clock(ms: ms))
                            .font(Theme.surahMeta)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(surah.nameSimple), \(surah.versesCount) verses")

            downloadMenu(surah)
        }
        .padding(.vertical, Theme.spacingXs)
    }

    // MARK: - Per-surah download menu

    private func downloadMenu(_ surah: Surah) -> some View {
        Menu {
            Button {
                env.play(chapter: surah.id, reciter: reciterID)
            } label: {
                Label("Play", systemImage: "play.fill")
            }
            downloadAction(surah)
        } label: {
            Image(systemName: "ellipsis")
                .imageScale(.large)
                .foregroundStyle(Theme.textSecondary)
                // 48pt of hit area (an icon-only control must be tappable
                // without a magnifier), but no disc: 114 discs would read
                // as 114 buttons and drown the row.
                .frame(width: Theme.controlDiameter, height: Theme.controlDiameter)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options for \(surah.nameSimple)")
    }

    @ViewBuilder
    private func downloadAction(_ surah: Surah) -> some View {
        switch env.downloads.state(reciter: reciterID, chapter: surah.id) {
        case .notDownloaded:
            Button {
                env.downloads.enqueue(reciter: reciterID, chapter: surah.id)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
        case .failed(let reason):
            Button {
                env.downloads.retry(reciter: reciterID, chapter: surah.id)
            } label: {
                Label("Retry download", systemImage: "arrow.clockwise")
            }
            // Shown disabled in the menu so the retry has a reason attached.
            Text(reason)
        case .queued, .downloading:
            Button(role: .destructive) {
                env.downloads.cancel(reciter: reciterID, chapter: surah.id)
            } label: {
                Label("Cancel download", systemImage: "xmark.circle")
            }
        case .downloaded:
            Button(role: .destructive) {
                env.downloads.remove(reciter: reciterID, chapter: surah.id)
            } label: {
                Label("Remove download", systemImage: "trash")
            }
        }
    }
}
