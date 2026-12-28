import QuranCore
import SwiftUI

/// "Guess the Ayah": a random Uthmani ayah from the selected surah range is
/// shown and the player picks its surah from five options. Every ayah comes
/// from the bundled Quran data, and the correct surah is always one of the
/// five.
///
/// Feedback lights the chosen row green or red, then the quiz moves on to the
/// next ayah on its own. The Listen row plays the ayah on a private player
/// that is not the main transport, so nothing on screen — no pill, no Now
/// Playing, no transport control — can give the surah away.
struct AyahQuizView: View {
    @ObservedObject var env: AppEnvironment
    @StateObject private var audio = QuizAyahPlayer()

    @State private var round: Round
    @State private var chosenID: Int?
    @State private var correctCount = 0
    @State private var answeredCount = 0
    @State private var sheet: RangeSheet?
    @State private var advanceTask: Task<Void, Never>?

    private enum RangeSheet: Int, Identifiable {
        case start, end
        var id: Int { rawValue }
    }

    init(env: AppEnvironment) {
        self.env = env
        _round = State(initialValue: Self.makeRound(env: env, excluding: nil))
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.homeSectionGap) {
                    scoreLine
                    rangeSection
                    ayahBlock(proxy.size.width)
                    listenToAyahRow
                    optionsSection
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
        .onChange(of: env.quizStartChapter) { _, _ in restartForRange() }
        .onChange(of: env.quizEndChapter) { _, _ in restartForRange() }
        .onDisappear {
            advanceTask?.cancel()
            advanceTask = nil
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
        .buttonStyle(.plain)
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

    private func ayahBlock(_ width: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: Theme.homeItemGap) {
            Text(round.prompt.text)
                .font(Theme.quizAyahFont(for: width))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
                .lineSpacing(Theme.spacingSm)
                .frame(maxWidth: .infinity, alignment: .trailing)

            if chosenID != nil {
                Text("\(answerSurah.nameSimple) • Ayah \(round.prompt.ayahIndex + 1)")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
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
    private var listenToAyahRow: some View {
        Button(action: listenToAyah) {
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
        .buttonStyle(.plain)
        .accessibilityLabel("Listen to this ayah by Yasser Al-Dosari")
    }

    private func listenToAyah() {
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

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: Theme.homeItemGap) {
            SectionLabel(text: "Choose the surah")
            VStack(spacing: 0) {
                ForEach(round.options, id: \.id) { option in
                    optionRow(option)
                }
            }
        }
    }

    private func optionRow(_ surah: Surah) -> some View {
        let revealed = chosenID != nil
        let isAnswer = surah.id == round.prompt.chapter
        let isChosen = chosenID == surah.id
        let fill: Color? = revealed && isChosen
            ? (isAnswer ? Theme.pinnedGreen : Theme.answerWrong)
            : nil
        let textColor: Color = fill != nil
            ? Color.white
            : (revealed && isAnswer ? Theme.pinnedGreen : Theme.textPrimary)
        return Button { choose(surah) } label: {
            HStack(spacing: Theme.spacingMd) {
                Text(surah.nameSimple)
                    .font(Theme.homePrimary)
                    .foregroundStyle(textColor)
                Spacer(minLength: 0)
                if revealed && isAnswer {
                    Image(systemName: "checkmark")
                        .font(Theme.homeSecondary.weight(.semibold))
                        .foregroundStyle(fill != nil ? Color.white : Theme.pinnedGreen)
                } else if revealed && isChosen {
                    Image(systemName: "xmark")
                        .font(Theme.homeSecondary.weight(.semibold))
                        .foregroundStyle(Color.white)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .background {
                if let fill {
                    RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .fill(fill)
                        .padding(.vertical, 6)
                        .padding(.horizontal, -Theme.spacingSm)
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(revealed)
        .accessibilityLabel(surah.nameSimple)
        .accessibilityHint(
            revealed && isAnswer ? "Correct surah" : (revealed && isChosen ? "Your answer, incorrect" : "")
        )
    }

    private var answerSurah: Surah {
        env.loader.surah(round.prompt.chapter)
            ?? env.loader.chapters.first { $0.id == round.prompt.chapter }
            ?? Surah(id: 0, nameSimple: "", nameArabic: "", translatedName: "",
                     versesCount: 0, revelationPlace: "", pages: [])
    }

    private func choose(_ surah: Surah) {
        guard chosenID == nil else { return }
        chosenID = surah.id
        answeredCount += 1
        if surah.id == round.prompt.chapter { correctCount += 1 }
        advanceTask?.cancel()
        advanceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            advance()
        }
    }

    private func advance() {
        advanceTask = nil
        audio.stop()
        round = Self.makeRound(env: env, excluding: round.prompt.key)
        chosenID = nil
    }

    private func restartForRange() {
        advanceTask?.cancel()
        advanceTask = nil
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

    /// Candidate ayahs drawn from the surahs in the range. Ayahs long enough
    /// to be identifiable but short enough to fit comfortably on a phone are
    /// preferred, so a round is never a one-word verse or a full page of
    /// script; very short surahs still contribute through the fallback.
    private static func makePool(
        _ loader: QuranBundleLoader,
        from startChapter: Int,
        through endChapter: Int
    ) -> [AyahPrompt] {
        let lower = min(startChapter, endChapter)
        let upper = max(startChapter, endChapter)
        var preferred: [AyahPrompt] = []
        var fallback: [AyahPrompt] = []
        for surah in loader.chapters where (lower...upper).contains(surah.id) {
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
        }
        return preferred.isEmpty ? fallback : preferred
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
