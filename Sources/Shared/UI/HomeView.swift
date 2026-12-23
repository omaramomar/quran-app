import QuranCore
import SwiftUI

/// Home, in plain transparent typography on the app's near-black background.
///
/// Every block follows the same two-line pattern: primary ink over secondary
/// ink, with no cards, pills, buttons or photograph behind it. The active
/// reciter and surah at the top is the reference treatment for the screen.
///
/// Resume lives on that top text (no separate Continue card), and the sleep
/// timer lives in Now Playing's menu (no Timed Listening card) — both stay
/// reachable without any of the old loud surfaces on this screen.
struct HomeView: View {
    @ObservedObject var env: AppEnvironment

    /// Khatma goal editing (plan D1): whether the editor sheet is up, and the
    /// whole-hour seed its stepper opens on. The seed is rewritten from the
    /// resolved target every time the sheet opens, so it can never carry a
    /// stale reciter's length into a new one.
    @State private var showingGoalEditor = false
    @State private var goalHours = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingSection) {
                topNames
                allSurahsEntry
                popularReciters
                recentlyListened
                khatmaProgress
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSection)
            .padding(.bottom, Theme.spacingSection)
        }
        .scrollIndicators(.hidden)
        .scrollContentBackground(.hidden)
        .navigationTitle("Home")
    }

    /// The active reciter and surah, at the very top of Home. Tapping the text
    /// resumes the last listening position, so `Settings.resumeChapter` and
    /// `resumeMs` still have a reader without a Continue card or play circle.
    private var topNames: some View {
        Button {
            if env.history.totalSeconds() > 0 {
                env.resumeLastPosition()
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(env.loader.reciter(env.settings.reciterID)?.displayName
                     ?? env.engine.currentReciter?.displayName ?? "")
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text((env.engine.currentSurah
                      ?? env.loader.surah(env.settings.resumeChapter))?
                     .nameSimple ?? "")
                    .font(Theme.cardSubtitle)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(
            env.history.totalSeconds() > 0 ? "Resume listening from here" : ""
        )
    }

    // MARK: - All surahs

    /// The global surah list has to be reachable from somewhere; a plain text
    /// row keeps it on Home without the capsule that used to carry it.
    private var allSurahsEntry: some View {
        NavigationLink(value: Route.allSurahs) {
            HStack(spacing: Theme.spacingSm) {
                Text("All surahs")
                    .font(Theme.surahName)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("114")
                    .font(Theme.surahMeta)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(alignment: .bottom) { rowDivider }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Popular reciters

    private var popularReciters: some View {
        VStack(alignment: .leading, spacing: Theme.spacingMd) {
            SectionLabel(text: "Popular reciters")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Theme.spacingScreen) {
                    ForEach(popularRecitersList, id: \.id) { reciter in
                        NavigationLink(value: Route.reciterDetail(reciter.id)) {
                            VStack(spacing: Theme.spacingSm) {
                                HeroImage(reciterID: reciter.id)
                                    .frame(width: 64, height: 64)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle().strokeBorder(Theme.hairline, lineWidth: 1)
                                    )
                                Text(reciter.displayName)
                                    .font(Theme.surahMeta)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .frame(width: 78)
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
        VStack(alignment: .leading, spacing: Theme.spacingMd) {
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
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(surah?.nameSimple ?? "")
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(TimeFormat.clock(seconds: item.seconds))
                        .font(Theme.timestamp)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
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

    // MARK: - Khatma progress

    private var khatmaProgress: some View {
        // One definition of 100%: a stored goal when there is one, the active
        // reciter's full mushaf otherwise. The text, the bar and the editor's
        // seed all derive from this one `target`, so none of them can measure
        // against a different denominator than the others.
        let target = env.history.khatmaTargetSeconds(
            stored: env.settings.khatmaTargetSeconds,
            reciterTotalSeconds: env.loader.totalDurationMs(reciter: env.settings.reciterID) / 1000
        )
        let percent = env.history.khatmaPercent(target: target)
        // Plan D1: a goal *below* the mushaf would otherwise read "Khatma
        // progress 100%" while the Quran is unfinished — a quiet lie. The
        // label therefore names whichever target it is actually measuring
        // against, and never claims a khatma when the number is a personal goal.
        let isGoal = env.settings.khatmaTargetSeconds != nil

        return VStack(alignment: .leading, spacing: Theme.spacingMd) {
            HStack(alignment: .firstTextBaseline) {
                Text(isGoal ? "Listening goal" : "Khatma progress")
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("\(percent)%")
                    .font(Theme.metric)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .layoutPriority(1)
            }
            Text(isGoal ? "Goal • \(TimeFormat.clock(seconds: target))"
                        : "Full mushaf • \(TimeFormat.clock(seconds: target))")
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
            progressBar(percent, isGoal: isGoal)
            Button {
                goalHours = nearestHours(target)
                showingGoalEditor = true
            } label: {
                Text(isGoal ? "Edit listening goal" : "Set a listening goal")
                    .font(Theme.cardSubtitle)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $showingGoalEditor) {
            NavigationStack {
                KhatmaGoalEditor(env: env, hours: goalHours)
            }
            .presentationBackground(Theme.bgPrimary)
        }
    }

    private func progressBar(_ percent: Int, isGoal: Bool) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width * CGFloat(percent) / 100
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(Theme.trackRemaining)
                Capsule(style: .continuous).fill(Theme.accent).frame(width: width)
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel(isGoal ? "Listening goal" : "Khatma progress")
        .accessibilityValue("\(percent) percent of \(isGoal ? "the goal" : "the full mushaf")")
    }

    /// The whole-hour seed the editor's stepper opens on (plan D1: hours,
    /// 1...999). A stored goal is always whole hours and comes back exact;
    /// `nil` resolves to the mushaf, whose length is not a whole number of
    /// hours — so the seed is the *nearest* hour, the closest stand the
    /// control can offer. Nothing is written until the user actually steps,
    /// so opening and dismissing the sheet leaves the target untouched.
    private func nearestHours(_ seconds: Int) -> Int {
        min(999, max(1, Int((Double(seconds) / 3600).rounded())))
    }
}

// MARK: - Listening goal editor (plan D1)

/// The sheet that edits `Settings.khatmaTargetSeconds`.
///
/// One wart, documented rather than hidden: a stored goal is **pinned in
/// seconds at the moment it is written**, so it does not follow a reciter
/// change afterwards — the recitation the user chose when they set it stays
/// the length being measured. `nil` always resolves to the active reciter's
/// mushaf at read time, which is exactly why "Use full mushaf" writes `nil`
/// and why `nil` stays the default.
///
/// Every write goes through `env.update` — the sanctioned settings mutation
/// path, which sanitises, persists, and notifies the engine in one place, so
/// a step cannot land on screen but not on disk.
private struct KhatmaGoalEditor: View {
    @ObservedObject var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    /// Whole hours, seeded by Home from the resolved target the moment the
    /// sheet opens.
    @State private var hours: Int

    init(env: AppEnvironment, hours: Int) {
        self.env = env
        _hours = State(initialValue: hours)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSection) {
            Text("How much listening counts as finished.")
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Stepper(value: hoursBinding, in: 1...999) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Goal length")
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text(TimeFormat.clock(seconds: hours * 3600))
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
            }
            .tint(Theme.accent)
            .accessibilityLabel("Goal length in hours")

            Button {
                env.update { $0.khatmaTargetSeconds = nil }
                dismiss()
            } label: {
                Text("Use full mushaf")
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, Theme.pillInset)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule(style: .continuous).fill(Theme.pillBackground))
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Follows whichever reciter is active")

            Spacer()
        }
        .padding(.horizontal, Theme.spacingScreen)
        .padding(.top, Theme.spacingSection)
        .padding(.bottom, Theme.spacingSection)
        .frame(maxWidth: .infinity, alignment: .leading)
        .navigationTitle("Listening goal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private var hoursBinding: Binding<Int> {
        Binding(
            get: { hours },
            set: { next in
                hours = next
                env.update { $0.khatmaTargetSeconds = next * 3600 }
            }
        )
    }
}
