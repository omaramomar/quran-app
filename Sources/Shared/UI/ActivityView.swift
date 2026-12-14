import QuranCore
import SwiftUI

/// Activity (spec §4): Total Time and Streak, a Most Listened bar chart with
/// reciter avatars, the Surah Progress ring, and the ranked Most Listened
/// Surahs — the five blocks in the spec's order, every number read from the
/// one append-only log (§3.6) so this screen and Home can never disagree
/// about what has been listened to.
///
/// Reached from the Settings tab (§4: "Activity is reached from this tab"),
/// pushed as `Route.activity` rather than given a tab of its own.
struct ActivityView: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        let total = env.history.totalSeconds()

        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingSection) {
                if total <= 0 {
                    emptyState
                } else {
                    statCards(total: total)
                    mostListened
                    surahProgress
                    mostListenedSurahs
                }
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSection)
            .padding(.bottom, Theme.spacingSection)
        }
        .hideChromeOnScroll(env: env)
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle("Activity")
    }

    // MARK: - Empty

    /// A fresh install is all zeroes: the screen says so once, in its own
    /// sentence, instead of laying out a grid of `0` cards that reads as
    /// instrumentation which failed to load. The single empty-state treatment
    /// is the same one Home and All Surahs use, so "no data yet" looks
    /// deliberate everywhere it appears.
    private var emptyState: some View {
        EmptyStateView(
            systemImage: "chart.bar",
            title: "Nothing listened yet",
            message: "Play a surah and your listening time, streak and charts will collect here."
        )
        .padding(.top, Theme.spacingSection)
    }

    // MARK: - Total time and streak (spec §4: two half-width cards)

    private func statCards(total: Int) -> some View {
        let streak = env.history.streak()
        return HStack(alignment: .top, spacing: Theme.spacingMd) {
            statCard(title: "Total time",
                     systemImage: "hourglass",
                     value: TimeFormat.clock(seconds: total))
            statCard(title: "Streak",
                     systemImage: "flame",
                     value: streak == 1 ? "1 day" : "\(streak) days",
                     a11yValue: streak == 1 ? "1 day in a row" : "\(streak) days in a row")
        }
    }

    /// One half-width metric tile: a glyph, a label, and the number at
    /// `Theme.metric` — the same size the Khatma card's percentage uses, so a
    /// headline number is recognisably the same component on every screen.
    private func statCard(title: String,
                          systemImage: String,
                          value: String,
                          a11yValue: String? = nil) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.spacingSm) {
                HStack(spacing: Theme.spacingXs) {
                    Image(systemName: systemImage)
                        .font(.system(size: Theme.cardIconSize, weight: .regular))
                        .foregroundStyle(Theme.textPrimary)
                    Text(title)
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(value)
                    .font(Theme.metric)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(a11yValue ?? value)
    }

    // MARK: - Most listened (spec §4: bar chart, reciter avatars)

    private var mostListened: some View {
        let stats = reciterStats
        return VStack(alignment: .leading, spacing: Theme.spacingMd) {
            SectionLabel(text: "Most listened")
            GlassCard {
                if stats.isEmpty {
                    // Seconds the log could attribute to no reciter still
                    // count toward Total Time; only this chart is empty, so
                    // the card explains itself rather than rendering a void.
                    Text("Nothing attributed to a reciter yet.")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: Theme.spacingMd) {
                        ForEach(stats) { stat in
                            reciterRow(stat, maxSeconds: stats.first?.seconds ?? 1)
                        }
                    }
                }
            }
        }
    }

    private func reciterRow(_ stat: ReciterStat, maxSeconds: Int) -> some View {
        HStack(spacing: Theme.spacingSm) {
            // The thumbnail Home's grids already use — one component for
            // "reciter's picture", not a second one born for a bar chart.
            HeroImage(reciterID: stat.reciter)
                .frame(width: 40, height: 40)
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(Theme.hairline, lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: Theme.spacingXs) {
                HStack(spacing: Theme.spacingSm) {
                    Text(stat.name)
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: Theme.spacingSm)
                    Text(TimeFormat.clock(seconds: stat.seconds))
                        .font(Theme.timestamp)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }

                GeometryReader { proxy in
                    let width = proxy.size.width * CGFloat(stat.seconds) / CGFloat(max(1, maxSeconds))
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous).fill(Theme.trackRemaining)
                        Capsule(style: .continuous).fill(Theme.accent).frame(width: width)
                    }
                }
                .frame(height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stat.name), \(TimeFormat.clock(seconds: stat.seconds)) listened")
    }

    // MARK: - Surah progress (spec §4: ring `{n}/114`)

    private var surahProgress: some View {
        let listed = env.history.listedChapters(
            durationsMs: env.loader.durationsMsByChapter(reciter: env.settings.reciterID)
        ).count
        let total = env.loader.chapters.count
        return VStack(alignment: .leading, spacing: Theme.spacingMd) {
            SectionLabel(text: "Surah progress")
            GlassCard {
                HStack(spacing: Theme.spacingMd) {
                    progressRing(listed: listed, total: total)
                    Text("A surah is listed once you have heard \(listedThresholdPercent)% of it.")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// The ring: same 4pt weight the scrubber draws its elapsed portion at,
    /// so a progress arc reads as a progress arc wherever it appears. The
    /// count sits in the middle because `{n}/114` *is* the number (spec §4);
    /// the arc only says how far from the full mushaf that count is.
    private func progressRing(listed: Int, total: Int) -> some View {
        // `trim` is only defined over 0...1, so a chapter id the timings file
        // outlived can never push the arc past the full circle.
        let fraction = total > 0 ? min(1.0, Double(listed) / Double(total)) : 0.0
        return ZStack {
            Circle()
                .stroke(Theme.trackRemaining, lineWidth: Theme.scrubberElapsed)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Theme.accent,
                        style: StrokeStyle(lineWidth: Theme.scrubberElapsed, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(listed)/\(total)")
                .font(Theme.metric)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
        }
        .frame(width: 120, height: 120)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Surah progress")
        .accessibilityValue("\(listed) of \(total) surahs listed")
    }

    /// Read from the threshold constant rather than written into the copy, so
    /// the sentence cannot drift away from the rule All Surahs applies.
    private var listedThresholdPercent: Int {
        Int((History.listedThreshold * 100).rounded())
    }

    // MARK: - Most listened surahs (spec §4: ranked list)

    private var mostListenedSurahs: some View {
        let stats = chapterStats
        return VStack(alignment: .leading, spacing: Theme.spacingMd) {
            SectionLabel(text: "Most listened surahs")
            GlassCard {
                VStack(spacing: 0) {
                    ForEach(stats) { stat in
                        chapterRow(stat)
                        if stat.chapter != stats.last?.chapter {
                            Rectangle()
                                .fill(Theme.hairline)
                                .frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private func chapterRow(_ stat: ChapterStat) -> some View {
        HStack(spacing: Theme.spacingMd) {
            Text("\(stat.rank)")
                .font(Theme.surahMeta)
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 24, alignment: .leading)

            Text(surahName(stat.chapter))
                .font(Theme.surahName)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: Theme.spacingSm)

            Text(TimeFormat.clock(seconds: stat.seconds))
                .font(Theme.surahMeta)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
        .padding(.vertical, Theme.spacingSm)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stat.rank). \(surahName(stat.chapter))")
        .accessibilityValue("\(TimeFormat.clock(seconds: stat.seconds)) listened")
    }

    // MARK: - Data

    /// An id the bundle no longer names still gets a row rather than a gap.
    private func surahName(_ id: Int) -> String {
        env.loader.surah(id)?.nameSimple ?? "Surah \(id)"
    }

    /// A logged reciter id the bundle no longer carries (one dropped for
    /// always 404ing, say) still holds real seconds, so its bar stays — a row
    /// with an honest fallback name beats a chart that silently loses time.
    private var reciterStats: [ReciterStat] {
        env.history.topReciters(limit: 5).map { row in
            ReciterStat(reciter: row.reciter,
                        name: env.loader.reciter(row.reciter)?.displayName
                            ?? "Unknown reciter",
                        seconds: row.seconds)
        }
    }

    /// Rank 1 is the most-listened surah. The rank comes from the ordering
    /// the log already produced rather than from a second sort here, so the
    /// number in the row and the order of the rows can never diverge.
    private var chapterStats: [ChapterStat] {
        env.history.topChapters(limit: 10).enumerated().map { index, row in
            ChapterStat(rank: index + 1, chapter: row.chapter, seconds: row.seconds)
        }
    }
}

// MARK: - Row models

/// One row of the Most Listened chart: the log's total plus the name the
/// bundle gives that reciter today. A struct rather than a bare tuple so the
/// row can be `ForEach`ed and carry its own label.
private struct ReciterStat: Identifiable {
    let reciter: Int
    let name: String
    let seconds: Int
    var id: Int { reciter }
}

/// One row of Most Listened Surahs: its position in the ranking, decided
/// once when the list is built.
private struct ChapterStat: Identifiable {
    let rank: Int
    let chapter: Int
    let seconds: Int
    var id: Int { chapter }
}
