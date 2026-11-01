import QuranCore
import SwiftUI

/// The Mushaf reader: one surah in Uthmani script, laid out as a continuous
/// page rather than a list of cards.
///
/// Colours are the point of this screen as much as the text is. Every run of
/// letters carries its tajweed rule from the bundled edition and is painted by
/// `Theme.tajweed(_:)`; the Aa panel controls size, colour, and meaning
/// without leaving the page.
///
/// It is deliberately **not** synced to playback: the audio bar is one bar
/// away, and a page that jumps while you read is worse than a page that stays
/// still. "Listen to this surah" starts the audio if you want it.
struct MushafReaderView: View {
    @ObservedObject var env: AppEnvironment
    let chapter: Int

    @Environment(\.scenePhase) private var scenePhase

    @State private var showsControls = false
    @State private var showsLegend = false
    @State private var visibleAyah: Int?
    @State private var verses: [[TajweedSegment]] = []
    @State private var bismillah: [TajweedSegment] = []
    @State private var translations: [String] = []
    @State private var tajweedAvailable = true
    @State private var didScroll = false

    var body: some View {
        VStack(spacing: 0) {
            if showsControls {
                controlsRow
            }
            content
        }
        .background(Theme.bgPrimary.ignoresSafeArea())
        .navigationTitle(surah?.nameSimple ?? "Mushaf")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showsControls.toggle()
                    }
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel("Reading controls")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                moreMenu
            }
        }
        .sheet(isPresented: $showsLegend) {
            TajweedLegendView()
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.bgPrimary)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { recordPosition() }
        }
        .onDisappear { recordPosition() }
    }

    // MARK: - Data

    private var surah: Surah? { env.loader.surah(chapter) }
    private var verseCount: Int { surah?.versesCount ?? 0 }

    /// The five places a reader stops before the bar: size down, size up, and
    /// the two reading layers. All four write through `env.update`, so the
    /// choice survives the next launch.
    private var controlsRow: some View {
        HStack(spacing: Theme.spacingMd) {
            CircleIconButton(text: "A\u{2212}", label: "Decrease text size") {
                env.adjustMushafTextSize(by: -SettingsStore.mushafTextSizeStep)
            }
            .disabled(atMinimumSize)
            .opacity(atMinimumSize ? 0.4 : 1)

            CircleIconButton(text: "A+", label: "Increase text size") {
                env.adjustMushafTextSize(by: SettingsStore.mushafTextSizeStep)
            }
            .disabled(atMaximumSize)
            .opacity(atMaximumSize ? 0.4 : 1)

            Spacer(minLength: Theme.spacingSm)

            if tajweedAvailable {
                ChipButton(title: "Tajweed", isSelected: env.settings.mushafTajweed) {
                    env.update { $0.mushafTajweed.toggle() }
                }
            }
            ChipButton(title: "Meaning", isSelected: env.settings.mushafTranslation) {
                env.update { $0.mushafTranslation.toggle() }
            }
        }
        .padding(.horizontal, Theme.spacingScreen)
        .padding(.vertical, Theme.spacingSm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }

    private var atMinimumSize: Bool {
        env.settings.mushafTextSize <= SettingsStore.minimumMushafTextSize
    }

    private var atMaximumSize: Bool {
        env.settings.mushafTextSize >= SettingsStore.maximumMushafTextSize
    }

    private var moreMenu: some View {
        Menu {
            Button {
                env.play(chapter: chapter, reciter: env.settings.reciterID)
            } label: {
                Label("Listen to this surah", systemImage: "play.fill")
            }
            if tajweedAvailable {
                Button {
                    showsLegend = true
                } label: {
                    Label("Tajweed key", systemImage: "paintpalette")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Mushaf options")
    }

    // MARK: - Page

    @ViewBuilder
    private var content: some View {
        if verseCount == 0 {
            EmptyStateView(
                systemImage: "book.closed",
                title: "No text to read",
                message: "This surah's text is not in the bundled dataset."
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.spacingSection) {
                        header
                        ForEach(1...verseCount, id: \.self) { ayah in
                            ayahBlock(ayah)
                                .id(ayah)
                        }
                        footer
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Theme.spacingScreen)
                    .padding(.bottom, Theme.spacingSection)
                }
                .scrollIndicators(.hidden)
                .scrollPosition(id: $visibleAyah, anchor: .top)
                .scrollContentBackground(.hidden)
                .task(id: chapter) {
                    await load()
                    guard !didScroll else { return }
                    didScroll = true
                    // The first layout pass has to exist before `scrollTo`
                    // can land on a row; one beat later it does.
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    // Only the surah that was actually open resumes mid-page.
                    // The footer's Previous/Next push a new chapter while
                    // `mushafAyah` still belongs to the old one, and reusing
                    // it would land Al-Kahf on ayah 110 because Al-Baqarah
                    // stopped there.
                    let target = env.settings.mushafChapter == chapter
                        ? min(max(env.settings.mushafAyah, 1), verseCount)
                        : 1
                    if target > 1 {
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: Theme.spacingSm) {
            Text(surah?.nameArabic ?? "")
                .font(Theme.mushafHeaderArabic)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)

            Text("\(surah?.nameSimple ?? "") · \(verseCount) verses")
                .font(Theme.surahMeta)
                .foregroundStyle(Theme.textSecondary)

            if chapter != 1, chapter != 9, !bismillah.isEmpty {
                Text(attributed(bismillah, ayah: nil))
                    .font(Theme.mushafTextSize(env.settings.mushafTextSize - 4))
                    .lineSpacing(Theme.mushafLineSpacing(env.settings.mushafTextSize - 4))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.top, Theme.spacingSm)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.spacingSm)
        .padding(.bottom, Theme.spacingMd)
        .accessibilityElement(children: .combine)
    }

    private func ayahBlock(_ ayah: Int) -> some View {
        VStack(alignment: .trailing, spacing: Theme.spacingSm) {
            Text(attributed(segments(for: ayah), ayah: ayah))
                .font(Theme.mushafTextSize(env.settings.mushafTextSize))
                .lineSpacing(Theme.mushafLineSpacing(env.settings.mushafTextSize))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .textSelection(.enabled)

            if env.settings.mushafTranslation, let translation = translation(for: ayah) {
                Text(translation)
                    .font(Theme.translation)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Theme.spacingSm)
        .padding(.vertical, Theme.spacingXs)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        let previous = PlaybackRules.previousChapter(before: chapter,
                                                     chapterIDs: env.loader.chapterIDs)
        let next = PlaybackRules.nextChapter(after: chapter,
                                             chapterIDs: env.loader.chapterIDs)
        return HStack(spacing: Theme.spacingSm) {
            NavigationLink(value: Route.mushaf(previous)) {
                footerPill("Previous surah")
            }
            NavigationLink(value: Route.mushaf(next)) {
                footerPill("Next surah")
            }
        }
        .padding(.top, Theme.spacingSection)
    }

    private func footerPill(_ title: String) -> some View {
        Text(title)
            .font(Theme.cardTitle)
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, Theme.pillInset)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Capsule(style: .continuous).fill(Theme.pillBackground))
            .contentShape(Capsule(style: .continuous))
    }

    // MARK: - Text

    private func segments(for ayah: Int) -> [TajweedSegment] {
        let index = ayah - 1
        guard verses.indices.contains(index) else { return [] }
        return verses[index]
    }

    private func translation(for ayah: Int) -> String? {
        let index = ayah - 1
        guard translations.indices.contains(index) else { return nil }
        let line = translations[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }

    /// Builds one ayah as a single attributed run so Arabic shapes across the
    /// whole verse, with the closing `۝` + Arabic numeral in quiet grey.
    ///
    /// `foregroundColor` on each run is the only attribute used: the font,
    /// size, and line height stay view-level so A−/A+ changes all of them at
    /// once instead of rebuilding text attributes per keystroke.
    private func attributed(_ segments: [TajweedSegment], ayah: Int?) -> AttributedString {
        var out = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            if env.settings.mushafTajweed, let rule = segment.rule {
                piece.foregroundColor = Theme.tajweed(rule.group)
            }
            out.append(piece)
        }
        if let ayah {
            var end = AttributedString(" \u{06DD}" + ArabicNumerals.string(ayah))
            end.foregroundColor = Theme.textSecondary
            out.append(end)
        }
        return out
    }

    // MARK: - Loading & position

    /// Decodes the chapter off the main actor. The Mushaf is the only screen
    /// that reads 2.5 MB of tajweed text, and doing that on a push would drop
    /// the animation and the first frame together.
    private func load() async {
        let loader = env.loader
        let chapter = self.chapter
        let result = await Task.detached {
            () -> ([[TajweedSegment]], [TajweedSegment], [String], Bool) in
            let tajweed = loader.tajweed(chapter: chapter)
            let plain = loader.verses(chapter: chapter).map {
                [TajweedSegment(text: $0, rule: nil)]
            }
            return (
                tajweed ?? plain,
                loader.tajweed(chapter: 1)?.first ?? [],
                loader.translation(chapter: chapter),
                loader.hasTajweed
            )
        }.value
        guard chapter == self.chapter else { return }
        verses = result.0
        bismillah = result.1
        translations = result.2
        tajweedAvailable = result.3
    }

    /// Writes where the page stopped. Called on background and on pop, not on
    /// every scroll frame: one write per reading session is enough for the
    /// index to be true next time.
    private func recordPosition() {
        let ayah = min(max(visibleAyah ?? env.settings.mushafAyah, 1), max(verseCount, 1))
        env.recordMushafPosition(chapter: chapter, ayah: ayah)
    }
}
