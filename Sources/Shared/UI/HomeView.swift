import QuranCore
import SwiftUI

/// Home over the cloudy parallax background.
///
/// The active reciter and surah at the top is the plain two-line reference
/// treatment; tapping it opens Now Playing. Playback Settings below it picks
/// a starting verse, ending verse and reciter for continuous range playback.
/// The transparent Recently listened rows have roomy spacing and no loud cards.
/// The Continue, Timed Listening, All surahs and listening goal are gone from
/// Home; the sleep timer remains in Now Playing and All surahs remains in
/// Reciters.
struct HomeView: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.homeSectionGap) {
                topNames
                PlaybackRangeView(env: env)
                popularReciters
                recentlyListened
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.homeTopInset)
            .padding(.bottom, Theme.homeSectionGap)
        }
        .scrollIndicators(.hidden)
        .hideChromeOnScroll(env: env)
        .parallaxBackground()
        .navigationTitle("Home")
    }

    /// The active reciter and surah, at the very top of Home. Tapping the text
    /// opens Now Playing rather than starting playback from a stored position.
    private var topNames: some View {
        Button {
            env.openNowPlaying()
        } label: {
            VStack(alignment: .leading, spacing: Theme.spacingXs) {
                Text(env.loader.reciter(env.settings.reciterID)?.displayName
                     ?? env.engine.currentReciter?.displayName ?? "")
                    .font(Theme.homePrimary)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text((env.engine.currentSurah
                      ?? env.loader.surah(env.settings.resumeChapter))?
                     .nameSimple ?? "")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Open Now Playing")
    }

    // MARK: - Popular reciters

    private var popularReciters: some View {
        VStack(alignment: .leading, spacing: Theme.homeItemGap) {
            SectionLabel(text: "Popular reciters")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Theme.homeItemGap) {
                    ForEach(popularRecitersList, id: \.id) { reciter in
                        NavigationLink(value: Route.reciterDetail(reciter.id)) {
                            VStack(spacing: Theme.spacingMd) {
                                HeroImage(reciterID: reciter.id)
                                    .frame(width: 72, height: 72)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle().strokeBorder(Theme.hairline, lineWidth: 1)
                                    )
                                Text(reciter.displayName)
                                    .font(Theme.homeSecondary)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .frame(width: 88)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.spacingScreen)
            }
            // Bleeds past the screen gutter so the row runs off the right edge,
            // which is how a horizontal row says it continues — then re-insets
            // its content so the first avatar lines up with every other block.
            .padding(.horizontal, -Theme.spacingScreen)
        }
    }

    /// "Popular" can only mean popular *here* — there is no global play count
    /// in the bundle. So: most-listened first, ties keeping bundle order, cut
    /// at eight. With no history it degrades to the first eight in bundle
    /// order, which is a fine quick-access row rather than a misleading claim.
    private var popularRecitersList: [Reciter] {
        // One definition of "seconds by reciter" (spec §3.6: all queries read
        // from the same store) — the fold used to live here, one line away
        // from the Activity screen asking the same question.
        let secondsByReciter = env.history.secondsByReciter()
        let scored = env.loader.reciters.enumerated().map { index, reciter in
            (index: index, reciter: reciter, score: secondsByReciter[reciter.id] ?? 0)
        }
        let ordered = scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        return ordered.prefix(8).map { $0.reciter }
    }

    // MARK: - Recently listened

    private var recentlyListened: some View {
        VStack(alignment: .leading, spacing: Theme.homeItemGap) {
            SectionLabel(text: "Recently listened")
            let items = env.history.recent(4)
            if items.isEmpty {
                EmptyStateView(
                    systemImage: "clock.arrow.circlepath",
                    title: "Nothing yet",
                    message: "Surahs you listen to will collect here."
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(items, id: \.self) { item in
                        recentRow(item)
                    }
                }
            }
        }
    }

    private func recentRow(_ item: History.RecentItem) -> some View {
        let surah = env.loader.surah(item.chapter)
        return Button {
            env.play(chapter: item.chapter, reciter: item.reciter)
        } label: {
            HStack(spacing: Theme.spacingMd) {
                HeroImage(reciterID: item.reciter)
                    .frame(width: 44, height: 44)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: Theme.spacingXs) {
                    Text(surah?.nameSimple ?? "")
                        .font(Theme.homePrimary)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(TimeFormat.clock(seconds: item.seconds))
                        .font(Theme.homeSecondary)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .overlay(alignment: .bottom) { rowDivider }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Play \(surah?.nameSimple ?? "surah"), \(TimeFormat.clock(seconds: item.seconds)) listened"
        )
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
    }

}
