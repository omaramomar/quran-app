import QuranCore
import SwiftUI
import UIKit

/// "Guess the Ayah": a random Uthmani ayah from the selected surah range is
/// shown and the player picks its surah from five options. Every ayah comes
/// from the bundled Quran data, and the correct surah is always one of the
/// five.
///
/// Feedback lights the chosen row green or red (wrong picks shake), reveals
/// the correct surah with its ayah number underneath, then the quiz moves on
/// to the next ayah on its own. The Listen row plays the ayah on a private
/// player that is not the main transport, so nothing on screen can give the
/// surah away.
struct AyahQuizView: View {
    @ObservedObject var env: AppEnvironment
    @StateObject private var audio = QuizAyahPlayer()

    @State private var round: Round?
    @State private var chosenID: Int?
    @State private var correctCount = 0
    @State private var answeredCount = 0
    @State private var sheet: RangeSheet?
    @State private var advanceTask: Task<Void, Never>?
    @State private var shakeTask: Task<Void, Never>?
    @State private var shakeOffset: CGFloat = 0

    private enum RangeSheet: Int, Identifiable {
        case start, end
        var id: Int { rawValue }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.homeSectionGap) {
                    scoreLine
                    rangeSection
                    if let round {
                        ayahBlock(round, proxy.size.width)
                        listenToAyahRow(round)
                        optionsSection(round)
                    }
                }
                .padding(.horizontal, Theme.spacingScreen)
                .padding(.top, Theme.homeTopInset)
                .padding(.bottom, Theme.homeSectionGap)
            }
            .scrollIndicators(.hidden)
            .scrollContentBackground(.hidden)
            .hideChromeOnScroll(env: env)
            .parallaxBackground()
        }
        .navigationTitle("Guess the Ayah")
        .sheet(item: $sheet) { active in
            rangeSheet(active)
                .background(Theme.bgPrimary.ignoresSafeArea())
                .presentationBackground(Theme.bgPrimary)
                .presentationDetents([.height(320)])
                .presentationDragIndicator(.visible)
        }
        .onAppear { ensureRound() }
        .onChange(of: env.quizStartChapter) { _, _ in restartForRange() }
        .onChange(of: env.quizEndChapter) { _, _ in restartForRange() }
        .onDisappear {
            advanceTask?.cancel()
            advanceTask = nil
            shakeTask?.cancel()
            shakeTask = nil
            audio.stop()
        }
    }

    private var scoreLine: some View {
        HStack(spacing: Theme.spacingSm) {
            Text("Which surah is this ayah from?")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
            if answeredCount > 0 {
                Text("\(correctCount) / \(answeredCount)")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.25), value: answeredCount)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Surah range

    private var rangeSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSm) {
            SectionLabel(text: "Surah range")
            HStack(spacing: Theme.spacingSm) {
                rangeField(
                    label: "From",
                    chapter: env.quizStartChapter
                ) { sheet = .start }
                rangeField(
                    label: "To",
                    chapter: env.quizEndChapter
                ) { sheet = .end }
            }
        }
    }

    private func rangeField(
        label: String,
        chapter: Int,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: Theme.spacingXs) {
                    Text(surahName(chapter))
                        .font(Theme.homePrimary)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(Theme.homeSecondary.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, Theme.spacingMd)
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.rangeFieldBorder, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(QuizPressStyle())
        .accessibilityLabel("\(label) surah")
        .accessibilityValue(surahName(chapter))
        .accessibilityHint("Choose the surah range the ayah is drawn from")
    }

    private func rangeSheet(_ active: RangeSheet) -> some View {
        VStack(spacing: Theme.spacingSm) {
            Text(active == .start ? "Starting Surah" : "Ending Surah")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.spacingMd)
            Picker(
                active == .start ? "Starting Surah" : "Ending Surah",
                selection: active == .start ? startBinding : endBinding
            ) {
                ForEach(env.loader.chapters, id: \.id) { surah in
                    Text("\(surah.id) · \(surah.nameSimple)").tag(surah.id)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .padding(.horizontal, Theme.spacingScreen)
            Spacer(minLength: 0)
        }
    }

    private var startBinding: Binding<Int> {
        Binding(
            get: { env.quizStartChapter },
            set: { env.updateQuizRange(start: $0) }
        )
    }

    private var endBinding: Binding<Int> {
        Binding(
            get: { env.quizEndChapter },
            set: { env.updateQuizRange(end: $0) }
        )
    }

    private func surahName(_ chapter: Int) -> String {
        env.loader.surah(chapter)?.nameSimple ?? ""
    }

    // MARK: - Ayah

    private func ayahBlock(_ round: Round, _ width: CGFloat) -> some View {
        Text(round.prompt.text)
            .font(Theme.quizAyahFont(for: width))
            .foregroundStyle(Theme.textPrimary)
            .multilineTextAlignment(.trailing)
            .lineSpacing(Theme.spacingSm)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.vertical, Theme.homeItemGap)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .accessibilityElement(children: .combine)
    }

    /// Plays this exact ayah with Yasser Al-Dosari (97) on the quiz's own
    /// player, seeking to the ayah's start and stopping before the next verse
    /// begins. Play-only: there is no pause control or track title to expose
    /// the surah while the question is still open.
    private func listenToAyahRow(_ round: Round) -> some View {
        Button { listenToAyah(round) } label: {
            HStack(spacing: Theme.spacingMd) {
                Image(systemName: audio.isPlaying ? "speaker.wave.2.fill" : "play.fill")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textPrimary)
                Text("Listen to this ayah · Yasser Al-Dosari")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(QuizPressStyle())
        .accessibilityLabel("Listen to this ayah by Yasser Al-Dosari")
    }

    private func listenToAyah(_ round: Round) {
        let reciterID = 97
        let chapter = round.prompt.chapter
        let ayah = round.prompt.ayahIndex + 1
        guard let timings = env.loader.timings(reciter: reciterID, chapter: chapter),
              timings.ranges.indices.contains(ayah - 1)
        else { return }
        let startMs = timings.ranges[ayah - 1][0]
        let endMs = timings.ranges[ayah - 1][1]
        let resolved = env.source.resolve(
            reciter: reciterID,
            chapter: chapter,
            manifest: env.downloadStore.manifest
        )
        let url: URL
        switch resolved {
        case .local(let local): url = local
        case .stream(let stream): url = stream
        case .unavailable: return
        }
        // Keep the main recitation quiet while the quiz clip speaks, without
        // handing the ayah to the main transport.
        if env.engine.isPlaying || env.engine.isBuffering {
            env.engine.pause()
        }
        audio.play(url: url, startMs: startMs, endMs: endMs)
    }

    // MARK: - Options

    private func optionsSection(_ round: Round) -> some View {
        VStack(alignment: .leading, spacing: Theme.homeItemGap) {
            SectionLabel(text: "Choose the surah")
            VStack(spacing: 0) {
                ForEach(round.options, id: \.id) { option in
                    optionRow(option, round: round)
                }
            }
        }
    }

    private func optionRow(_ surah: Surah, round: Round) -> some View {
        let revealed = chosenID != nil
        let isAnswer = surah.id == round.prompt.chapter
        let isChosen = chosenID == surah.id
        let isWrongPick = revealed && isChosen && !isAnswer
        // The correct row always lights green once the answer is revealed,
        // whether the player picked it or not. A wrong pick lights red.
        let fill: Color? = revealed
            ? (isAnswer ? Theme.pinnedGreen : (isChosen ? Theme.answerWrong : nil))
            : nil
        let textColor: Color = fill != nil
            ? Color.white
            : (revealed && isAnswer ? Theme.pinnedGreen : Theme.textPrimary)
        return Button { choose(surah, round: round) } label: {
            HStack(spacing: Theme.spacingMd) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(surah.nameSimple)
                        .font(Theme.homePrimary)
                        .foregroundStyle(textColor)
                    if revealed && isAnswer {
                        Text("Ayah \(round.prompt.ayahIndex + 1)")
                            .font(Theme.homeSecondary)
                            .foregroundStyle(Color.white.opacity(0.9))
                    }
                }
                Spacer(minLength: 0)
                if revealed && isAnswer {
                    Image(systemName: "checkmark")
                        .font(Theme.homeSecondary.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .transition(.scale.combined(with: .opacity))
                } else if isWrongPick {
                    Image(systemName: "xmark")
                        .font(Theme.homeSecondary.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(fill ?? Color.clear)
                    .shadow(
                        color: (fill ?? Color.clear).opacity(fill == nil ? 0 : 0.75),
                        radius: fill == nil ? 0 : 14
                    )
                    .padding(.horizontal, -Theme.spacingSm)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(QuizPressStyle())
        .disabled(revealed)
        .scaleEffect(fill == nil ? 1 : 1.04)
        .offset(x: isWrongPick ? shakeOffset : 0)
        .animation(.spring(response: 0.3, dampingFraction: 0.52), value: chosenID)
        .accessibilityLabel(surah.nameSimple)
        .accessibilityHint(
            revealed && isAnswer
                ? "Correct surah, Ayah \(round.prompt.ayahIndex + 1)"
                : (isWrongPick ? "Your answer, incorrect" : "")
        )
    }

    private func choose(_ surah: Surah, round: Round) {
        guard chosenID == nil else { return }
        chosenID = surah.id
        answeredCount += 1
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if surah.id == round.prompt.chapter {
            correctCount += 1
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            startShake()
        }
        advanceTask?.cancel()
        advanceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            guard !Task.isCancelled else { return }
            advance()
        }
    }

    /// Physical head-shake for a wrong pick. Driven with explicit steps
    /// rather than a single implicit animation so it is visible every time,
    /// and cancelled the moment the round advances or the screen closes.
    private func startShake() {
        shakeTask?.cancel()
        shakeOffset = 0
        shakeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 30_000_000)
            let steps: [CGFloat] = [-14, 12, -10, 8, -5, 2, 0]
            for step in steps {
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 0.055)) {
                    shakeOffset = step
                }
                try? await Task.sleep(nanoseconds: 55_000_000)
            }
        }
    }

    private func ensureRound() {
        guard round == nil else { return }
        round = Self.makeRound(env: env, excluding: nil)
    }

    private func advance() {
        advanceTask = nil
        shakeTask?.cancel()
        shakeTask = nil
        shakeOffset = 0
        audio.stop()
        round = Self.makeRound(env: env, excluding: round?.prompt.key)
        chosenID = nil
    }

    private func restartForRange() {
        advanceTask?.cancel()
        advanceTask = nil
        shakeTask?.cancel()
        shakeTask = nil
        shakeOffset = 0
        audio.stop()
        chosenID = nil
        round = Self.makeRound(env: env, excluding: nil)
    }

    // MARK: - Prompt building

    /// Removes the display-only Quranic annotation signs — waqf stops, silent
    /// letter marks, rub el hizb, sajdah — that at quiz type size read as
    /// stray circles between words. Letters, harakat, dagger alif and small
    /// waw/yeh remain untouched; only the quiz's rendered copy is trimmed.
    private static func displayText(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x06D6...0x06E4, 0x06E7...0x06ED: return false
            default: return true
            }
        }))
    }

    /// The whole Quran's quiz prompts, trimmed once per launch.
    ///
    /// Building this used to happen in `AyahQuizView.init`, which SwiftUI
    /// re-runs whenever the parent re-renders — on every engine tick, tap and
    /// scroll — and thousands of Unicode filters per render made the entire
    /// app crawl. The store is now built once, lazily, the first time the
    /// quiz opens; every later round is a cheap range filter over it.
    private enum PromptStore {
        static var isBuilt = false
        static var preferred: [Int: [AyahPrompt]] = [:]
        static var fallback: [Int: [AyahPrompt]] = [:]
    }

    private static func buildPromptStoreIfNeeded(_ loader: QuranBundleLoader) {
        guard !PromptStore.isBuilt else { return }
        PromptStore.isBuilt = true
        for surah in loader.chapters {
            var preferred: [AyahPrompt] = []
            var fallback: [AyahPrompt] = []
            for (index, raw) in loader.verses(chapter: surah.id).enumerated() {
                let text = displayText(raw)
                guard text.count >= 8, text.count <= 180 else { continue }
                let prompt = AyahPrompt(chapter: surah.id, ayahIndex: index, text: text)
                if (25...180).contains(raw.count) {
                    preferred.append(prompt)
                } else {
                    fallback.append(prompt)
                }
            }
            PromptStore.preferred[surah.id] = preferred
            PromptStore.fallback[surah.id] = fallback
        }
    }

    private static func makePool(
        _ loader: QuranBundleLoader,
        from startChapter: Int,
        through endChapter: Int
    ) -> [AyahPrompt] {
        buildPromptStoreIfNeeded(loader)
        let lower = min(startChapter, endChapter)
        let upper = max(startChapter, endChapter)
        var pool: [AyahPrompt] = []
        for chapter in lower...upper {
            pool.append(contentsOf: PromptStore.preferred[chapter] ?? [])
        }
        if pool.isEmpty {
            for chapter in lower...upper {
                pool.append(contentsOf: PromptStore.fallback[chapter] ?? [])
            }
        }
        return pool
    }

    private static func makeRound(
        env: AppEnvironment,
        excluding lastKey: String?
    ) -> Round {
        let chapters = env.loader.chapters
        var pool = makePool(
            env.loader,
            from: env.quizStartChapter,
            through: env.quizEndChapter
        )
        if pool.isEmpty {
            pool = makePool(env.loader, from: 1, through: env.loader.chapters.count)
        }
        let candidates = lastKey == nil
            ? pool
            : pool.filter { $0.key != lastKey }
        let prompt = (candidates.isEmpty ? pool : candidates).randomElement()
            ?? AyahPrompt(chapter: 1, ayahIndex: 0, text: "")

        let lower = min(env.quizStartChapter, env.quizEndChapter)
        let upper = max(env.quizStartChapter, env.quizEndChapter)
        let range = lower...upper
        var used = Set([prompt.chapter])
        var options: [Surah] = []
        let inRange = chapters.filter { range.contains($0.id) && !used.contains($0.id) }.shuffled()
        let outside = chapters.filter { !range.contains($0.id) && !used.contains($0.id) }.shuffled()
        for candidate in inRange + outside where options.count < 4 {
            guard !used.contains(candidate.id) else { continue }
            used.insert(candidate.id)
            options.append(candidate)
        }
        if let answer = chapters.first(where: { $0.id == prompt.chapter }) {
            options.append(answer)
        }
        options.shuffle()
        return Round(prompt: prompt, options: options)
    }
}

/// A small press-down scale for the quiz's controls, so a tap always feels
/// acknowledged even before the answer state changes.
private struct QuizPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct AyahPrompt {
    let chapter: Int
    let ayahIndex: Int
    let text: String
    var key: String { "\(chapter):\(ayahIndex)" }
}

private struct Round {
    let prompt: AyahPrompt
    let options: [Surah]
}
