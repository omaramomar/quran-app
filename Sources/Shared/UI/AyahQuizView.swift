import QuranCore
import SwiftUI

/// "Guess the Ayah": a random Uthmani ayah is shown and the player picks its
/// surah from five options. Every ayah comes from the bundled Quran data, and
/// the correct surah is always one of the five.
struct AyahQuizView: View {
    @ObservedObject var env: AppEnvironment

    @State private var pool: [AyahPrompt]
    @State private var round: Round
    @State private var chosenID: Int?
    @State private var correctCount = 0
    @State private var answeredCount = 0

    init(env: AppEnvironment) {
        self.env = env
        let pool = Self.makePool(env.loader)
        let first = Self.makeRound(pool: pool, chapters: env.loader.chapters, excluding: nil)
        _pool = State(initialValue: pool)
        _round = State(initialValue: first)
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.homeSectionGap) {
                    scoreLine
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
        }
        .background(Theme.bgPrimary.ignoresSafeArea())
        .navigationTitle("Guess the Ayah")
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

    /// Plays this exact ayah with Yasser Al-Dosari (97), seeking to the ayah's
    /// start from his bundled timing map so the player begins on the verse
    /// shown rather than at the start of the surah.
    private var listenToAyahRow: some View {
        Button(action: listenToAyah) {
            HStack(spacing: Theme.spacingMd) {
                Image(systemName: "play.fill")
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
        let ayah = round.prompt.ayahIndex + 1
        var start = 0
        var stop: Int?
        if let timings = env.loader.timings(reciter: reciterID, chapter: round.prompt.chapter),
           timings.ranges.indices.contains(ayah - 1) {
            start = timings.ranges[ayah - 1][0]
            // Stop just before the next ayah begins rather than carrying on
            // through the surah, and never reveal the ayah number on screen.
            stop = max(start + 1, timings.ranges[ayah - 1][1] - 120)
        }
        env.play(
            chapter: round.prompt.chapter,
            reciter: reciterID,
            atMs: start,
            stopAfterMs: stop
        )
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: Theme.homeItemGap) {
            SectionLabel(text: "Choose the surah")
            VStack(spacing: 0) {
                ForEach(round.options, id: \.id) { option in
                    optionRow(option)
                }
            }
            if chosenID != nil {
                Button(action: nextRound) {
                    HStack(spacing: Theme.spacingSm) {
                        Text("Next ayah")
                            .font(Theme.homePrimary)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right")
                            .font(Theme.homeSecondary)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func optionRow(_ surah: Surah) -> some View {
        let revealed = chosenID != nil
        let isAnswer = surah.id == round.prompt.chapter
        let isWrongChoice = revealed && chosenID == surah.id && !isAnswer
        return Button { choose(surah) } label: {
            HStack(spacing: Theme.spacingMd) {
                Text(surah.nameSimple)
                    .font(Theme.homePrimary)
                    .foregroundStyle(isWrongChoice ? Theme.textSecondary : Theme.textPrimary)
                Spacer(minLength: 0)
                if revealed && isAnswer {
                    Image(systemName: "checkmark")
                        .font(Theme.homeSecondary.weight(.semibold))
                        .foregroundStyle(Theme.pinnedGreen)
                } else if isWrongChoice {
                    Image(systemName: "xmark")
                        .font(Theme.homeSecondary.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(revealed)
        .accessibilityLabel(surah.nameSimple)
        .accessibilityHint(
            revealed && isAnswer ? "Correct surah" : (isWrongChoice ? "Your answer, incorrect" : "")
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
    }

    private func nextRound() {
        round = Self.makeRound(
            pool: pool,
            chapters: env.loader.chapters,
            excluding: round.prompt.key
        )
        chosenID = nil
    }

    /// Only ayahs long enough to be identifiable but short enough to fit
    /// comfortably on a phone are used, so a round is never a one-word verse
    /// or a full page of script.
    private static func makePool(_ loader: QuranBundleLoader) -> [AyahPrompt] {
        var prompts: [AyahPrompt] = []
        for surah in loader.chapters {
            for (index, text) in loader.verses(chapter: surah.id).enumerated()
            where (25...180).contains(text.count) {
                prompts.append(AyahPrompt(chapter: surah.id, ayahIndex: index, text: text))
            }
        }
        return prompts
    }

    private static func makeRound(
        pool: [AyahPrompt],
        chapters: [Surah],
        excluding lastKey: String?
    ) -> Round {
        let candidates = lastKey == nil
            ? pool
            : pool.filter { $0.key != lastKey }
        let prompt = candidates.randomElement() ?? pool.randomElement()
            ?? AyahPrompt(chapter: 1, ayahIndex: 0, text: "")
        var used = Set([prompt.chapter])
        var options: [Surah] = []
        while options.count < 4,
              let distractor = chapters.filter({ !used.contains($0.id) }).randomElement() {
            used.insert(distractor.id)
            options.append(distractor)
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
