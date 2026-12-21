import QuranCore
import SwiftUI

/// The Mushaf reader: the Uthmani text laid out as a page, not a list of ayah
/// cards.
///
/// An ayah is a sentence inside a surah, not a row of its own, so a chapter is
/// laid out as one paragraph with the ayah markers inline; the header and
/// bismillah are the only breaks on the page. Scrolling continues into the next
/// surah and the next, all the way to An-Nas, because the reader appends the
/// following chapter as the end of the current one comes into view.
///
/// The paragraph is cut into page-sized slices at its own line breaks
/// (`MushafTextLayout`). A surah as one `Text` is a hundred screens tall, which
/// a lazy scroll view cannot size and a text renderer cannot draw past the
/// first stretch; slices keep every row the height of a screen while the text
/// stays one continuous run. There is no gap, repeated line, or page edge to
/// see — the cut points are the line breaks CoreText already chose.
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
    /// Driven by a double tap: hides the nav controls and the bottom pill.
    @Binding var chromeHidden: Bool

    @Environment(\.scenePhase) private var scenePhase

    @State private var showsControls = false
    @State private var showsLegend = false
    @State private var showsSearch = false
    @State private var showsBookmarks = false
    @State private var selectedAyah: Int?
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @State private var rows: [MushafRow] = []
    @State private var loadedChapters: [Int] = []
    @State private var visibleRowID: Int?
    @State private var viewport: CGSize = .zero
    @State private var didLoad = false
    @State private var isLoading = false
    @State private var isAppending = false
    @State private var tajweedAvailable = false
    /// Set when the chapter has text but the page produced no lines: the font
    /// refused a glyph or the measure collapsed. Distinct from "this surah is
    /// not in the dataset", because the message and the fault are different.
    @State private var layoutFailed = false
    @State private var loadTask: Task<Void, Never>?

    /// The surah at the top of the viewport. The title, the listen action, and
    /// the saved position all follow the reader across surah boundaries.
    private var currentChapter: Int {
        if let visibleRowID {
            return visibleRowID / MushafRowID.stride
        }
        return loadedChapters.first ?? chapter
    }

    private var currentSurah: Surah? { env.loader.surah(currentChapter) }

    var body: some View {
        VStack(spacing: 0) {
            if showsControls {
                controlsRow
            }
            content
                .onTapGesture(count: 2) {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        chromeHidden.toggle()
                    }
                }
        }
        .background(Theme.bgPrimary.ignoresSafeArea())
        // No English surah title above the Mushaf. The Arabic banner below
        // is the heading; a double tap takes the remaining chrome away.
        .toolbar(chromeHidden ? .hidden : .automatic, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showsSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("Search surahs")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    bookmarks.toggle(chapter: currentChapter, page: currentPage)
                } label: {
                    Image(systemName: bookmarks.isBookmarked(currentChapter)
                        ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel(
                    bookmarks.isBookmarked(currentChapter)
                        ? "Remove bookmark" : "Bookmark this page"
                )
            }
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
        .sheet(isPresented: $showsSearch) {
            SurahSearchSheet(chapters: env.loader.chapters) { chapter in
                goTo(chapter: chapter)
            }
        }
        .sheet(isPresented: Binding(
            get: { selectedAyah != nil },
            set: { if !$0 { selectedAyah = nil } }
        )) {
            verseActions
        }
        .sheet(isPresented: $showsBookmarks) {
            BookmarkSheet(chapters: env.loader.chapters) { chapter in
                goTo(chapter: chapter)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { recordPosition() }
        }
        .onChange(of: visibleRowID) { _, newValue in
            guard let newValue else { return }
            // A surah is the finest position the flowing page can resume to,
            // and one write per surah is cheap enough to keep the continue
            // card true even if the app is killed.
            let chapter = newValue / MushafRowID.stride
            env.recordMushafPosition(chapter: chapter, ayah: 1)
            if chapter == loadedChapters.last {
                Task { await appendNextChapter() }
            }
        }
        .onChange(of: env.settings.mushafTextSize) { _, _ in restart() }
        .onChange(of: env.settings.mushafTajweed) { _, _ in restart() }
        .onChange(of: env.settings.mushafTranslation) { _, _ in restart() }
        .onDisappear {
            loadTask?.cancel()
            recordPosition()
        }
    }

    // MARK: - Controls

    /// The four places a reader stops before the bar: size down, size up, and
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

    private var verseActions: some View {
        Group {
            if let ayah = selectedAyah {
                NavigationStack {
                    VStack(alignment: .leading, spacing: Theme.spacingSection) {
                        Text("Verse \(ayah)")
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        if let text = verseTranslation(ayah) {
                            Text(text)
                                .font(Theme.translation)
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("No translation is bundled for this verse.")
                                .font(Theme.cardSubtitle)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Button {
                            listenToVerse(ayah)
                            selectedAyah = nil
                        } label: {
                            PillLabel(title: "Listen to this verse",
                                      systemImage: "play.fill")
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.spacingScreen)
                    .padding(.top, Theme.spacingSm)
                    .background(Theme.bgPrimary)
                    .navigationTitle("Verse options")
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { selectedAyah = nil }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.bgPrimary)
            }
        }
    }

    private func verseTranslation(_ ayah: Int) -> String? {
        let lines = env.loader.translation(chapter: currentChapter)
        guard lines.indices.contains(ayah - 1) else { return nil }
        return lines[ayah - 1]
    }

    private func listenToVerse(_ ayah: Int) {
        let reciter = env.settings.reciterID
        var start = 0
        if let timings = env.loader.timings(reciter: reciter, chapter: currentChapter),
           timings.ranges.indices.contains(ayah - 1),
           let first = timings.ranges[ayah - 1].first {
            start = first
        }
        env.play(chapter: currentChapter, reciter: reciter, atMs: start)
    }

    private var moreMenu: some View {
        Menu {
            Button {
                env.play(chapter: currentChapter, reciter: env.settings.reciterID)
            } label: {
                Label("Listen to this surah", systemImage: "play.fill")
            }
            Button {
                showsBookmarks = true
            } label: {
                Label("Bookmarks", systemImage: "bookmark")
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

    private var content: some View {
        GeometryReader { proxy in
            ZStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            rowView(row)
                                .onAppear { rowDidAppear(row) }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(
                        .horizontal,
                        Theme.mushafMargin(for: proxy.size.width)
                    )
                    // The unified player floats over the last row. Leave a
                    // full player height below the text so no ayah is hidden
                    // behind it on any device.
                    .padding(
                        .bottom,
                        Theme.controlPillPlayerHeight + Theme.spacingSection * 3
                    )
                }
                .hideChromeOnScroll(env: env)
                .scrollIndicators(.hidden)
                .scrollPosition(id: $visibleRowID, anchor: .top)
                .scrollContentBackground(.hidden)

                status
            }
            .onAppear { applyViewport(proxy.size) }
            .onChange(of: proxy.size) { _, size in applyViewport(size) }
        }
    }

    @ViewBuilder
    private var status: some View {
        if rows.isEmpty {
            if didLoad && !isLoading {
                if !Theme.mushafFontIsAvailable() {
                    EmptyStateView(
                        systemImage: "textformat",
                        title: "Uthmani font unavailable",
                        message: "The bundled Uthmani face did not load, so the Quran is not drawn. Reinstall the app to restore it."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if layoutFailed {
                    EmptyStateView(
                        systemImage: "textformat.abc",
                        title: "Could not draw this surah",
                        message: "The bundled Uthmani font could not render every mark on this page, so the reader refused it instead of showing a broken verse."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyStateView(
                        systemImage: "book.closed",
                        title: "No text to read",
                        message: "This surah's text is not in the bundled dataset."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ProgressView()
                    .tint(Theme.textSecondary)
                    .accessibilityLabel("Loading surah")
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: MushafRow) -> some View {
        switch row.content {
        case .header(let header):
            MushafSurahHeading(
                nameArabic: header.nameArabic,
                nameSimple: header.nameSimple,
                verseCount: header.verseCount,
                isFirst: header.isFirst,
                bismillah: header.bismillah
            )

        case .text(let slice):
            VStack(spacing: 0) {
                // A mushaf page ends with its number between two hairlines.
                // The first page has no rule above it: the surah heading is
                // already the page's opening furniture.
                if slice.index > 0 {
                    VStack(spacing: Theme.spacingXs) {
                        Rectangle()
                            .fill(Theme.textSecondary.opacity(0.26))
                            .frame(height: 0.5)
                        Text("\(slice.previousPageNumber ?? slice.pageNumber)")
                            .font(Theme.surahMeta)
                            .foregroundStyle(Theme.textSecondary)
                        Rectangle()
                            .fill(Theme.textSecondary.opacity(0.26))
                            .frame(height: 0.5)
                    }
                    .padding(.vertical, Theme.spacingSm)
                }
                MushafTextSliceView(slice: slice) { ayah in
                    selectedAyah = ayah
                }
            }

        case .meaningHeader:
            Text("Meaning")
                .font(Theme.cardTitle)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.spacingSection)
                .padding(.bottom, Theme.spacingSm)

        case .meaning(let line):
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacingSm) {
                Text("\(line.id)")
                    .font(Theme.surahMeta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 26, alignment: .trailing)

                Text(line.text)
                    .font(Theme.translation)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Theme.spacingXs)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Data

    /// The width the pages are drawn at has to be known before the surah is
    /// laid out: the cut points are its line breaks. Nothing is loaded until
    /// the first layout pass gives a real width, and a rotation or a split-view
    /// resize re-cuts from the surah being read.
    private func applyViewport(_ size: CGSize) {
        guard size.width > 1 else { return }
        let widthChanged = abs(size.width - viewport.width) > 0.5
        viewport = size

        if rows.isEmpty {
            guard !didLoad, !isLoading else { return }
            loadTask = Task { await load(chapter: chapter) }
            return
        }
        if widthChanged {
            restart()
        }
    }

    /// The canonical mushaf page currently under the top of the viewport.
    private var currentPage: Int {
        guard let visibleRowID,
              let row = rows.first(where: { $0.id == visibleRowID }) else { return 1 }
        if case .text(let slice) = row.content { return slice.pageNumber }
        return 1
    }

    /// Opens a surah by its canonical ID from search or a bookmark.
    private func goTo(chapter target: Int) {
        loadTask?.cancel()
        rows = []
        loadedChapters = []
        visibleRowID = nil
        didLoad = false
        isLoading = false
        layoutFailed = false
        loadTask = Task { await load(chapter: target) }
    }

    /// Relays the page after a size, layer, or colour change. Re-cutting a
    /// surah is cheap, and starting from the surah being read is predictable:
    /// the alternative is a page whose lines no longer match its stored slices.
    private func restart() {
        let target = currentChapter
        loadTask?.cancel()
        rows = []
        loadedChapters = []
        visibleRowID = nil
        didLoad = false
        isLoading = false
        layoutFailed = false
        loadTask = Task { await load(chapter: target) }
    }

    private func load(chapter target: Int) async {
        guard viewport.width > 0 else { return }
        layoutFailed = false
        // Without the bundled face there is nothing this reader is allowed to
        // draw. Returning before `buildRows` keeps `rows` empty, which is what
        // makes the "Uthmani font unavailable" state reachable; building only
        // the header row would leave a surah name over a blank page.
        guard Theme.mushafFontIsAvailable() else {
            didLoad = true
            return
        }
        isLoading = true
        defer { isLoading = false }

        guard let built = await buildRows(chapter: target) else {
            if !Task.isCancelled {
                // The bundle loaded earlier, so an empty page here means the
                // text exists but the font refused it — not a missing surah.
                // The empty state says which, because the fixes differ.
                layoutFailed = !env.loader.verses(chapter: target).isEmpty
                didLoad = true
            }
            return
        }
        guard !Task.isCancelled else { return }

        rows = built
        loadedChapters = [target]
        didLoad = true
        // `buildRows` has decoded the edition, so this is a cached read.
        tajweedAvailable = env.loader.hasTajweed
        visibleRowID = MushafRowID.id(chapter: target, offset: MushafRowID.Offset.header)
        await appendNextChapter()
    }

    /// Adds the next surah in mushaf order. Called when the last row of the
    /// last built chapter appears, which happens about a screen before it is
    /// read, and again if the viewport reaches that chapter's header.
    private func appendNextChapter() async {
        guard !isAppending, let last = loadedChapters.last, viewport.width > 0 else {
            return
        }
        let chapterIDs = env.loader.chapterIDs
        guard let index = chapterIDs.firstIndex(of: last),
              chapterIDs.indices.contains(index + 1)
        else { return }

        isAppending = true
        defer { isAppending = false }

        let next = chapterIDs[index + 1]
        guard let built = await buildRows(chapter: next) else { return }
        // A restart while the layout ran owns the list now; its rows win.
        guard loadedChapters.last == last, !rows.isEmpty else { return }
        rows.append(contentsOf: built)
        loadedChapters.append(next)
    }

    private func rowDidAppear(_ row: MushafRow) {
        guard row.id == rows.last?.id else { return }
        Task { await appendNextChapter() }
    }

    private func buildRows(chapter chapterID: Int) async -> [MushafRow]? {
        let loader = env.loader
        let textSize = env.settings.mushafTextSize
        let showsTajweed = env.settings.mushafTajweed
        let showsTranslation = env.settings.mushafTranslation
        let margin = Theme.mushafMargin(for: viewport.width)
        let width = max(180, viewport.width - margin * 2)
        let maxPageHeight = max(360, min(viewport.height * 0.9, 880))
        let isOpeningChapter = chapterID == chapter

        // Decoding, tafkhim, and the CoreText layout are the expensive part;
        // none of them needs the main actor.
        let task = Task.detached(priority: .userInitiated) { () -> [MushafRow]? in
            guard let surah = loader.surah(chapterID) else { return nil }

            // Canonical mushaf pages, keyed by surah and ayah. The reader
            // turns the page where the data says it does, not where the
            // current font happens to run out of room.
            let pageNumbers: [Int]? = {
                guard let url = Bundle.main.url(
                    forResource: "pages", withExtension: "json",
                    subdirectory: "QuranData"
                ),
                      let data = try? Data(contentsOf: url),
                      let all = try? JSONDecoder().decode(
                        [String: [Int]].self, from: data
                      )
                else { return nil }
                return all[String(chapterID)]
            }()

            let edition = loader.tajweed(chapter: chapterID)
            let verses: [[TajweedSegment]]
            if let edition {
                verses = edition.map(Tajweed.applyingTafkhim)
            } else {
                verses = loader.verses(chapter: chapterID).map {
                    [TajweedSegment(text: $0, rule: nil)]
                }
            }
            // A short chapter would silently renumber its remaining ayahs;
            // the loader promises the edition is complete, so refuse it
            // rather than print the wrong numbers.
            guard !verses.isEmpty, verses.count == surah.versesCount else {
                return nil
            }

            // The bismillah is verse 1 of Al-Fatihah; every other surah that
            // opens with it borrows that text. At-Tawbah has none. It is drawn
            // by the same CoreText page as the surah so its colours cannot
            // break the joins either, but it carries no ayah number.
            let bismillah: MushafTextSlice? = {
                guard chapterID != 1, chapterID != 9 else { return nil }
                let segments: [TajweedSegment]
                if let first = loader.tajweed(chapter: 1)?.first {
                    segments = Tajweed.applyingTafkhim(to: first)
                } else {
                    // Without the tajweed edition the page still has plain
                    // text; the bismillah must fall back with it.
                    guard let first = loader.verses(chapter: 1).first else { return nil }
                    segments = [TajweedSegment(text: first, rule: nil)]
                }
                return MushafTextLayout.slices(
                    verses: [segments],
                    textSize: textSize - 4,
                    width: width,
                    maxPageHeight: 400,
                    showsTajweed: showsTajweed,
                    showsAyahNumbers: false,
                    chapter: chapterID,
                    alignment: .center
                ).first
            }()

            var rows: [MushafRow] = []
            rows.append(
                MushafRow(
                    id: MushafRowID.id(chapter: chapterID, offset: MushafRowID.Offset.header),
                    chapter: chapterID,
                    content: .header(
                        MushafHeader(
                            isFirst: isOpeningChapter,
                            nameArabic: surah.nameArabic,
                            nameSimple: surah.nameSimple,
                            verseCount: surah.versesCount,
                            bismillah: bismillah
                        )
                    )
                )
            )

            let slices = MushafTextLayout.slices(
                verses: verses,
                textSize: textSize,
                width: width,
                maxPageHeight: maxPageHeight,
                showsTajweed: showsTajweed,
                // Each line is centred in the measure. CoreText still breaks
                // the paragraph at word boundaries and shapes every word; the
                // reader only places the finished line, so RTL order, joins,
                // tashkeel and ayah markers are untouched. Justification is
                // never requested — it reordered these lines on device.
                chapter: chapterID,
                alignment: .center,
                pageNumbers: pageNumbers
            )
            // `slices` is empty when the measured page has no lines at all —
            // which, for a chapter that has verses, means the font refused a
            // glyph or the layout collapsed. Returning `nil` makes the reader
            // say so; a header row alone would look like a surah with no text.
            guard !slices.isEmpty else { return nil }
            for slice in slices {
                rows.append(
                    MushafRow(
                        id: MushafRowID.id(
                            chapter: chapterID,
                            offset: MushafRowID.Offset.firstPage + slice.index
                        ),
                        chapter: chapterID,
                        content: .text(slice)
                    )
                )
            }

            if showsTranslation {
                let meanings = loader.translation(chapter: chapterID)
                    .enumerated()
                    .compactMap { index, line -> TranslationLine? in
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return nil }
                        return TranslationLine(id: index + 1, text: trimmed)
                    }
                if !meanings.isEmpty {
                    rows.append(
                        MushafRow(
                            id: MushafRowID.id(
                                chapter: chapterID,
                                offset: MushafRowID.Offset.meaningHeader
                            ),
                            chapter: chapterID,
                            content: .meaningHeader
                        )
                    )
                    for line in meanings {
                        rows.append(
                            MushafRow(
                                id: MushafRowID.id(
                                    chapter: chapterID,
                                    offset: MushafRowID.Offset.firstMeaning + line.id
                                ),
                                chapter: chapterID,
                                content: .meaning(line)
                            )
                        )
                    }
                }
            }
            return rows
        }
        return await task.value
    }

    /// Writes where the page stopped. The viewport is tracked at surah
    /// granularity because the text flows continuously — there is no row that
    /// corresponds to an ayah to scroll back to.
    private func recordPosition() {
        env.recordMushafPosition(chapter: currentChapter, ayah: 1)
    }
}

// MARK: - Row ids

/// Row ids pack the chapter and the row's place in it into one `Int`, so a
/// flat, lazily stacked list can still say which surah the viewport is in.
/// Every chapter's offsets stay well below the stride.
///
/// This is file-private and outside the view on purpose: the layout task
/// computes ids away from the main actor, and the view is main-actor isolated.
private enum MushafRowID {
    static let stride = 100_000

    enum Offset {
        static let header = 0
        static let firstPage = 1
        static let meaningHeader = 5_000
        static let firstMeaning = 5_001
    }

    nonisolated static func id(chapter: Int, offset: Int) -> Int {
        chapter * stride + offset
    }
}

// MARK: - Row model

/// One row of the flat scroll: a chapter header, one page of its Arabic, or
/// one line of its translation. All of them are about a screen tall at most.
private struct MushafRow: Identifiable {
    let id: Int
    let chapter: Int
    let content: Content

    enum Content {
        case header(MushafHeader)
        case text(MushafTextSlice)
        case meaningHeader
        case meaning(TranslationLine)
    }
}

private struct MushafHeader {
    let isFirst: Bool
    let nameArabic: String
    let nameSimple: String
    let verseCount: Int
    let bismillah: MushafTextSlice?
}

private struct TranslationLine: Identifiable, Sendable {
    let id: Int
    let text: String
}
