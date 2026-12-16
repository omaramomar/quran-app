import QuranCore
import SwiftUI

/// Home (spec §4), in the spec's order: Timed Listening, Popular reciters,
/// Recently listened, Khatma Progress.
///
/// The All Surahs entry is not in the spec's Home row but has to exist
/// somewhere: the global list is otherwise unreachable, since Reciters only
/// reaches per-reciter lists.
struct HomeView: View {
    @ObservedObject var env: AppEnvironment

    @State private var showingTimePicker = false
    @State private var chosenTime = Calendar.current
        .date(byAdding: .hour, value: 1, to: Date()) ?? Date()

    /// Khatma goal editing (plan D1): whether the editor sheet is up, and the
    /// whole-hour seed its stepper opens on. The seed is rewritten from the
    /// resolved target every time the sheet opens, so it can never carry a
    /// stale reciter's length into a new one.
    @State private var showingGoalEditor = false
    @State private var goalHours = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingSection) {
                if env.history.totalSeconds() > 0 {
                    continueCard
                }
                timedListeningCard
                allSurahsEntry
                popularReciters
                recentlyListened
                khatmaCard
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSection)
            .padding(.bottom, Theme.spacingSection)
        }
        .hideChromeOnScroll(env: env)
        .scrollIndicators(.hidden)
        // A calm neutral wash, darker toward the bottom. No decorative
        // shapes or effects — just a quiet surface for the cards.
        .background(
            LinearGradient(
                colors: [
                    Theme.homeBackgroundTop,
                    Theme.homeBackgroundBottom,
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .scrollContentBackground(.hidden)
        .navigationTitle("Home")
    }

    // MARK: - Continue

    /// Resume where the last session stopped.
    ///
    /// Absent until the app has something to resume *from*: a "Continue" pill
    /// on a fresh install would be claiming a history the user does not have.
    /// It also gives `Settings.resumeChapter` / `resumeMs` a reader — those are
    /// written on every backgrounding, and persisted state that nothing reads
    /// is a lie waiting to be caught.
    private var continueCard: some View {
        GlassCard {
            HStack(spacing: Theme.spacingMd) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Continue")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                    Text(env.loader.surah(env.settings.resumeChapter)?.nameSimple ?? "")
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                }
                Spacer(minLength: Theme.spacingSm)
                if env.settings.resumeMs > 0 {
                    Text(TimeFormat.clock(ms: env.settings.resumeMs))
                        .font(Theme.timestamp)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                CircleControl(systemImage: "play.fill",
                              emphasized: true,
                              label: "Continue listening") {
                    env.resumeLastPosition()
                }
            }
        }
    }

    // MARK: - Timed Listening (spec §4)

    private var timedListeningCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.spacingMd) {
                HStack(spacing: Theme.spacingMd) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: Theme.cardIconSize, weight: .regular))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 26, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Timed Listening")
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text(sleepSubtitle)
                            .font(Theme.cardSubtitle)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }

                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: Theme.spacingSm),
                        count: 3
                    ),
                    spacing: Theme.spacingSm
                ) {
                    ForEach(PlaybackRules.sleepDurations, id: \.minutes) { item in
                        ChipButton(title: item.label,
                                   isSelected: armedMinutes == item.minutes) {
                            toggleSleep(minutes: item.minutes)
                        }
                    }
                    ChipButton(title: "Until time",
                               isSelected: isArmedUntilTime,
                               systemImage: "clock") {
                        showingTimePicker.toggle()
                    }
                }

                if showingTimePicker {
                    untilTimePicker
                }

                if env.engine.sleepRemainingMs != nil {
                    cancelTimerRow
                }
            }
        }
    }

    /// Settings are what survives a relaunch; the engine is what is armed
    /// *now*, and a timer that expired on its own clears only the engine.
    /// Requiring both keeps the chip, the countdown line and the cancel row in
    /// step — otherwise the chip stays lit after playback has already been
    /// allowed to continue, and re-arming takes two taps because the first one
    /// merely clears a setting the engine no longer has.
    private var armedMinutes: Int? {
        guard env.engine.sleepRemainingMs != nil else { return nil }
        return env.settings.sleepMinutes
    }

    private var isArmedUntilTime: Bool {
        guard let minutes = armedMinutes, env.settings.sleepDeadline != nil else { return false }
        return !PlaybackRules.sleepDurations.contains { $0.minutes == minutes }
    }

    private var sleepSubtitle: String {
        guard let remaining = env.engine.sleepRemainingMs else {
            return "Fades and stops when the timer ends"
        }
        return "Fades and stops in \(TimeFormat.clock(ms: remaining))"
    }

    private func toggleSleep(minutes: Int) {
        if armedMinutes == minutes {
            env.cancelSleep()
        } else {
            env.startSleep(minutes: minutes)
        }
    }

    private var untilTimePicker: some View {
        DatePicker("Stop at", selection: $chosenTime, displayedComponents: .hourAndMinute)
            .datePickerStyle(.compact)
            .labelsHidden()
            .tint(Theme.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: chosenTime) { _, newTime in
                env.startSleep(until: newTime)
            }
            .accessibilityLabel("Stop at")
    }

    private var cancelTimerRow: some View {
        HStack {
            Spacer()
            Button {
                env.cancelSleep()
            } label: {
                Text("Cancel timer")
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, Theme.pillInset)
                    .padding(.vertical, Theme.spacingSm)
                    // Min height before the background, so the capsule grows
                    // to the tap target rather than the text being centred in
                    // a taller one with nothing behind it.
                    .frame(minHeight: 44)
                    .background(Capsule(style: .continuous).fill(Theme.pillBackground))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Keeps playback going and clears the timer")
        }
    }

    // MARK: - All surahs

    private var allSurahsEntry: some View {
        NavigationLink(value: Route.allSurahs) {
            PillLabel(title: "All surahs",
                      systemImage: "list.number",
                      trailingText: "114")
        }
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

    // MARK: - Recently listened (spec §4: 2×2, reciter thumb + duration)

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
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: Theme.spacingSm),
                        GridItem(.flexible(), spacing: Theme.spacingSm),
                    ],
                    spacing: Theme.spacingSm
                ) {
                    ForEach(items, id: \.self) { item in
                        recentCell(item)
                    }
                }
            }
        }
    }

    private func recentCell(_ item: History.RecentItem) -> some View {
        let surah = env.loader.surah(item.chapter)
        return Button {
            env.play(chapter: item.chapter, reciter: item.reciter)
        } label: {
            HStack(spacing: Theme.spacingSm) {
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
            .padding(Theme.spacingSm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cellBackground)
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Play \(surah?.nameSimple ?? "surah"), \(TimeFormat.clock(seconds: item.seconds)) listened"
        )
    }

    private var cellBackground: some View {
        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(Theme.bgCard)
    }

    // MARK: - Khatma progress

    private var khatmaCard: some View {
        // One definition of 100%: a stored goal when there is one, the active
        // reciter's full mushaf otherwise. The card, the bar and the editor's
        // seed all derive from this one `target`, so none of them can measure
        // against a different denominator than the others.
        let target = env.history.khatmaTargetSeconds(
            stored: env.settings.khatmaTargetSeconds,
            reciterTotalSeconds: env.loader.totalDurationMs(reciter: env.settings.reciterID) / 1000
        )
        let percent = env.history.khatmaPercent(target: target)
        // Plan D1: a goal *below* the mushaf would otherwise read "Khatma
        // progress 100%" while the Quran is unfinished — a quiet lie. The
        // card therefore names itself after whichever target it is actually
        // measuring against, and never claims a khatma when the number is a
        // personal goal.
        let isGoal = env.settings.khatmaTargetSeconds != nil

        return GlassCard {
            VStack(alignment: .leading, spacing: Theme.spacingMd) {
                HStack(spacing: Theme.spacingMd) {
                    Image(systemName: "book.closed")
                        .font(.system(size: Theme.cardIconSize, weight: .regular))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 26, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isGoal ? "Listening goal" : "Khatma progress")
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text(isGoal ? "Goal • \(TimeFormat.clock(seconds: target))"
                                    : "Full mushaf • \(TimeFormat.clock(seconds: target))")
                            .font(Theme.cardSubtitle)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Text("\(percent)%")
                        .font(Theme.metric)
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()
                        // At 320pt (SE) the texts either side of this shrink;
                        // "100%" has no break point, so it wins the space and
                        // the title/subtitle absorb it by wrapping instead.
                        .layoutPriority(1)
                    // The edit affordance has to clear 44pt without costing
                    // the percentage its space, so it wears the app's standard
                    // 48pt circle rather than a bare glyph that would sit
                    // inside the text as an untargetable pencil.
                    CircleIconButton(
                        systemImage: "pencil",
                        label: isGoal ? "Edit listening goal" : "Set a listening goal"
                    ) {
                        goalHours = nearestHours(target)
                        showingGoalEditor = true
                    }
                }

                // What this progress belongs to: the active reciter and the
                // surah the listener is on. Kept above the bar so the number
                // is never anonymous.
                HStack(spacing: Theme.spacingSm) {
                    Text(env.loader.reciter(env.settings.reciterID)?.displayName
                         ?? env.engine.currentReciter?.displayName ?? "")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: Theme.spacingXs)
                    Text((env.engine.currentSurah
                          ?? env.loader.surah(env.settings.resumeChapter))?
                         .nameSimple ?? "")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }

                progressBar(percent, isGoal: isGoal)
            }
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
        .frame(height: 6)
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
