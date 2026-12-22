import QuranCore
import SwiftUI

/// Synced Text (spec §7): the recited Uthmani text with ayah medallions, a
/// word-level highlight while this reciter's word segments are bundled, and
/// the English translation under every ayah — which is what makes Now
/// Playing's second card's pill truthful. §4's inventory lists exactly one
/// reading screen, so both card pills open this one (§2.3: tafsir content
/// does not exist, and the screen shows translation and does not pretend
/// otherwise).
///
/// Presented as a sheet over Now Playing so the player stays alive underneath:
/// "back to current aya" means back to the ayah the engine is on.
struct ReadingView: View {
    @ObservedObject var env: AppEnvironment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Toggles the A−/A+ row under the nav — spec §7's `AA` control.
    @State private var showsSizeControls = false
    /// The ayah nearest the centre of the viewport, reported by the scroll
    /// view itself rather than derived from content offset. `nil` until it
    /// has one, so a stale id can never show the pill wrongly.
    @State private var shownAyah: Int?
    /// Non-nil only while the share sheet is up.
    @State private var shareItems: [Any]?
    /// The current chapter's word segments for the reciter being played, or
    /// `nil` while they are still loading — and permanently `nil` when this
    /// reciter has no segments bundled, which is spec §7's degrade path:
    /// no chip, everything else intact. Loaded by `loadSegments()`, never
    /// read from the loader inside `body`.
    @State private var segments: [[[Double]]]?

    /// What a loaded batch of segments belongs to — a change to either half
    /// (new surah, reciter switched) makes the old batch stale.
    private struct SegmentsKey: Equatable {
        let chapter: Int
        let reciter: Int
    }

    private var engine: PlaybackEngine { env.engine }

    var body: some View {
        // `.zero`: the sections below do not want a gap between them — the
        // nav and the size row carry their own padding, so a spacing value
        // here would be a second, competing gap.
        VStack(spacing: .zero) {
            topNav
            if showsSizeControls {
                sizeRow
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.bgPrimary.ignoresSafeArea())
        // Spec §7: the player overlays the reading screen too. This screen
        // lives inside the Now Playing presentation, outside the tab stacks,
        // so it carries its own inset — player half only, because the tab
        // destinations are not reachable from under the player.
        .safeAreaInset(edge: .bottom) {
            UnifiedControlPill(env: env, showsNavigation: false)
                .padding(.horizontal, Theme.spacingScreen)
                .padding(.bottom, Theme.spacingSm)
        }
        .task(id: SegmentsKey(chapter: chapter, reciter: activeReciter)) {
            await loadSegments()
        }
        .edgeSwipeBack { env.closeReading() }
        .sheet(isPresented: shareBinding) {
            ShareCard(items: shareItems ?? []) { shareItems = nil }
                .presentationBackground(Theme.bgPrimary)
        }
    }

    /// Fetches this chapter's word segments off the render path.
    ///
    /// `segments.json` is the bundle's largest file; decoding it on the
    /// main actor mid-render would hitch the scroll. The detached task is
    /// not a child of the SwiftUI task — cancellation cannot stop a decode
    /// already in flight — so the reply is matched against the key that is
    /// current *now*, and a late answer for an old key is dropped instead
    /// of clobbering the new one.
    private func loadSegments() async {
        let key = SegmentsKey(chapter: chapter, reciter: activeReciter)
        let loader = env.loader
        // Only the loader (explicitly `@unchecked Sendable`) and plain `Int`s
        // cross into the detached task, so no isolation question about the
        // key itself can reach Swift 6's checker.
        let chapterID = key.chapter
        let reciterID = key.reciter
        let loaded = await Task.detached {
            loader.wordSegments(reciter: reciterID, chapter: chapterID)
        }.value
        guard key == SegmentsKey(chapter: chapter, reciter: activeReciter) else { return }
        segments = loaded
    }

    // MARK: - Top navigation (spec §7)

    private var topNav: some View {
        HStack(spacing: Theme.spacingMd) {
            CircleIconButton(systemImage: "chevron.left", label: "Close") {
                env.closeReading()
            }
            Spacer(minLength: Theme.spacingSm)
            CircleIconButton(systemImage: "square.and.arrow.up", label: "Share this ayah") {
                let text = shareText
                if !text.isEmpty {
                    shareItems = [text]
                }
            }
            CircleIconButton(systemImage: "textformat.size", label: "Text size") {
                showsSizeControls.toggle()
            }
        }
        .padding(.horizontal, Theme.spacingScreen)
        .padding(.top, Theme.spacingSm)
        .padding(.bottom, Theme.spacingXs)
    }

    // MARK: - AA control (spec §7)

    /// Two circles stepping the persisted size by 2 through 18...44, written
    /// through `env.update`, which is what sanitises and persists it. The row
    /// is hidden again by the same `textformat.size` button — a control that
    /// stays open is one the user has to dismiss some other way.
    private var sizeRow: some View {
        HStack(spacing: Theme.spacingMd) {
            CircleIconButton(text: "A\u{2212}", label: "Decrease text size") {
                adjustTextSize(by: -2)
            }
            .disabled(atMinimumTextSize)
            .opacity(atMinimumTextSize ? 0.4 : 1)

            CircleIconButton(text: "A+", label: "Increase text size") {
                adjustTextSize(by: 2)
            }
            .disabled(atMaximumTextSize)
            .opacity(atMaximumTextSize ? 0.4 : 1)

            Spacer(minLength: Theme.spacingSm)
        }
        .padding(.horizontal, Theme.spacingScreen)
        .padding(.top, Theme.spacingSm)
    }

    private var atMinimumTextSize: Bool {
        env.settings.textSize <= SettingsStore.minimumTextSize
    }

    private var atMaximumTextSize: Bool {
        env.settings.textSize >= SettingsStore.maximumTextSize
    }

    private func adjustTextSize(by delta: Double) {
        env.update {
            $0.textSize = min(max($0.textSize + delta, SettingsStore.minimumTextSize),
                              SettingsStore.maximumTextSize)
        }
    }

    // MARK: - Ayah list

    @ViewBuilder
    private var content: some View {
        if verseCount == 0 {
            EmptyStateView(
                systemImage: "text.alignleft",
                title: "No text to read",
                message: "This surah's text is not in the bundled dataset."
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ZStack(alignment: .bottom) {
                    ScrollView {
                        rows
                            .scrollTargetLayout()
                    }
                    .scrollPosition(id: $shownAyah, anchor: .center)
                    .scrollContentBackground(.hidden)
                    .onChange(of: engine.currentAyah) { _, ayah in
                        scrollTo(ayah, proxy: proxy, animated: true)
                    }
                    .onChange(of: chapter) { _, _ in
                        scrollTo(engine.currentAyah, proxy: proxy, animated: false)
                    }
                    .onAppear {
                        scrollTo(engine.currentAyah, proxy: proxy, animated: false)
                    }
                    .task {
                        // `onAppear` can fire before the sheet's first layout
                        // pass, which would leave a mid-surah opening parked
                        // at ayah 1. One beat later the rows exist, and the
                        // same no-animation jump is simply a no-op if the
                        // first attempt already landed.
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        scrollTo(engine.currentAyah, proxy: proxy, animated: false)
                    }

                    if showBackToCurrentPill {
                        backToCurrentPill(proxy: proxy)
                    }
                }
            }
        }
    }

    private var rows: some View {
        let verses = env.loader.verses(chapter: chapter)
        let translations = env.loader.translation(chapter: chapter)
        return VStack(alignment: .leading, spacing: Theme.spacingSection) {
            ForEach(1...verseCount, id: \.self) { ayah in
                let index = ayah - 1
                let isCurrent = engine.chapter != nil && ayah == engine.currentAyah
                AyahRow(
                    ayah: ayah,
                    arabic: index < verses.count ? verses[index] : "",
                    translation: index < translations.count ? translations[index] : "",
                    isCurrent: isCurrent,
                    activeToken: isCurrent ? activeToken : nil,
                    textSize: env.settings.textSize
                )
                // The engine ticks four times a second; without this every
                // row of the surah would re-render on a chip moving inside
                // one of them.
                .equatable()
                .id(ayah)
            }
        }
        .padding(.horizontal, Theme.spacingScreen)
        .padding(.top, Theme.spacingSm)
        .padding(.bottom, Theme.spacingSection)
    }

    // MARK: - Back to current aya (spec §7)

    /// Only while the centred ayah is a real ayah of this surah and is not
    /// the one the engine is on — a pill that appears wrongly is worse than
    /// one that never appears.
    private var showBackToCurrentPill: Bool {
        guard verseCount > 0, let shown = shownAyah else { return false }
        guard shown >= 1, shown <= verseCount else { return false }
        return shown != engine.currentAyah
    }

    private func backToCurrentPill(proxy: ScrollViewProxy) -> some View {
        Button {
            scrollTo(engine.currentAyah, proxy: proxy, animated: true)
        } label: {
            Text("Back to current aya")
                .font(Theme.cardTitle)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, Theme.pillInset)
                .frame(minHeight: 44)
                .background(
                    Capsule(style: .continuous)
                        .fill(Theme.bgCard)
                        .overlay(
                            Capsule(style: .continuous).stroke(Theme.hairline, lineWidth: 1)
                        )
                )
        }
        .padding(.bottom, Theme.spacingScreen)
    }

    /// Scrolls to `ayah`. Reduced motion replaces the 0.35s ease with an
    /// immediate jump — §7's animation is decoration, and the position is
    /// the same either way.
    private func scrollTo(_ ayah: Int, proxy: ScrollViewProxy, animated: Bool) {
        guard verseCount > 0, ayah >= 1, ayah <= verseCount else { return }
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(ayah, anchor: .center)
            }
        } else {
            proxy.scrollTo(ayah, anchor: .center)
        }
    }

    // MARK: - Share (spec §7)

    private var shareBinding: Binding<Bool> {
        Binding(
            get: { shareItems != nil },
            set: { isShowing in if !isShowing { shareItems = nil } }
        )
    }

    /// The ayah on screen is what gets shared — the one the user is looking
    /// at, falling back to the live ayah when the scroll view has not
    /// reported one yet.
    private var shareableAyah: Int {
        if let shown = shownAyah, verseCount > 0, shown >= 1, shown <= verseCount {
            return shown
        }
        return min(max(engine.currentAyah, 1), max(verseCount, 1))
    }

    /// §7's share payload: the ayah, its translation, and the attribution —
    /// reciter and surah names from the bundle, never hard-coded copy.
    private var shareText: String {
        guard chapter > 0, verseCount > 0 else { return "" }
        let ayah = shareableAyah
        let arabic = env.loader.ayahText(chapter: chapter, ayah: ayah)
        guard !arabic.isEmpty else { return "" }
        let translation = env.loader.translationLine(chapter: chapter, ayah: ayah)
        let reciterID = engine.reciterID ?? env.settings.reciterID
        let reciterName = env.loader.reciter(reciterID)?.name ?? ""
        let surahName = env.loader.surah(chapter)?.nameSimple ?? ""
        var text = arabic
        if !translation.isEmpty {
            text += "\n\n" + translation
        }
        text += "\n\u{2014} \(reciterName), \(surahName)"
        return text
    }

    // MARK: - Data

    private var chapter: Int { engine.chapter ?? 0 }

    private var verseCount: Int {
        guard chapter > 0 else { return 0 }
        return env.loader.surah(chapter)?.versesCount ?? 0
    }

    private var activeReciter: Int { engine.reciterID ?? 0 }

    /// Index of the word being spoken right now, or `nil` — the normal state
    /// inside a timing gap, and the permanent state when this reciter's
    /// segments are not bundled. Either way the recited ayah still reads as
    /// the active one; only the chip is dropped, so nothing flickers.
    ///
    /// Segment-to-token mapping is `AyahWordMap`'s job: its two regimes
    /// decide whether this reciter's numbering may light anything at all
    /// for this ayah, and a wrong word is worse than none (spec §7).
    /// Building a map is a split of a dozen tokens plus a walk of a couple
    /// of dozen segments; the expensive part — decoding `segments.json` —
    /// already happened off the main actor in `loadSegments()`.
    private var activeToken: Int? {
        guard let segments, segments.indices.contains(engine.currentAyah - 1) else { return nil }
        let text = env.loader.ayahText(chapter: chapter, ayah: engine.currentAyah)
        guard !text.isEmpty else { return nil }
        return AyahWordMap(text: text, segments: segments[engine.currentAyah - 1])
            .activeToken(atMs: engine.positionMs)
    }
}

// MARK: - Ayah row

/// One recited ayah: the word flow — closing with its medallion — and the
/// translation under it.
///
/// A value type rather than an inline `ForEach` closure so `.equatable()`
/// can skip the whole row while the engine ticks through another ayah's
/// words. The label carries all three lines for VoiceOver, because the
/// word-level views are decoration and would otherwise be read word by word.
private struct AyahRow: View, Equatable {
    let ayah: Int
    let arabic: String
    let translation: String
    /// The ayah the engine is reciting right now.
    let isCurrent: Bool
    /// Index of the spoken word inside `arabic`, or `nil` for no chip.
    let activeToken: Int?
    let textSize: Double

    static func == (lhs: AyahRow, rhs: AyahRow) -> Bool {
        lhs.ayah == rhs.ayah
            && lhs.arabic == rhs.arabic
            && lhs.translation == rhs.translation
            && lhs.isCurrent == rhs.isCurrent
            && lhs.activeToken == rhs.activeToken
            && lhs.textSize == rhs.textSize
    }

    private var words: [String] {
        arabic.split(separator: " ").map(String.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSm) {
            AyahFlow(lineSpacing: Theme.syncedLineSpacing(textSize)) {
                ForEach(words.indices, id: \.self) { index in
                    wordView(words[index], index: index)
                }
                // The medallion is the flow's last item, so the disc lands
                // where the Arabic stops — the RTL end of the ayah — and
                // each wrapped row centres at the column's true centre. A
                // leading column plus balancing padding, the arrangement
                // this replaces, centred the rows a hair off W/2.
                AyahMedallion(number: ayah, isCurrent: isCurrent)
                    .padding(.horizontal, Theme.spacingXs)
            }
            .font(Theme.syncedTextSize(textSize))
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)

            Text(translation)
                .font(Theme.translation)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ayah \(ayah). \(arabic) \(translation)")
    }

    /// The spoken word carries a capsule in `Theme.accentMuted`; every other
    /// word of the recited ayah is full-strength white, and the rest of the
    /// surah sits at 0.75 so the eye lands on what is being recited.
    ///
    /// Each word wears the same horizontal padding whether or not the chip
    /// is showing, so a highlight appearing at 4 Hz never reflows the line.
    private func wordView(_ word: String, index: Int) -> some View {
        Text(word)
            .foregroundStyle(isCurrent ? Theme.textPrimary : Theme.textPrimary.opacity(0.75))
            .padding(.horizontal, Theme.spacingXs)
            .background {
                if isCurrent && activeToken == index {
                    Capsule(style: .continuous).fill(Theme.accentMuted)
                }
            }
    }
}

// MARK: - Word flow

/// Lays one ayah out as word views wrapped into rows that read right to
/// left, each row centred.
///
/// A single `Text` cannot be told to wrap from the right, and it has no
/// background of its own to draw a word chip with — so the ayah is laid out
/// word by word instead. The container reports the width it was offered so
/// rows centre exactly where a centred `Text` would have sat.
struct AyahFlow: Layout {
    /// Gap between wrapped rows: `Theme.syncedLineSpacing(textSize)`, the
    /// generous line height §7 asks for so diacritics never overlap.
    let lineSpacing: CGFloat

    private struct Row {
        let indices: [Int]
        let width: CGFloat
        let height: CGFloat
    }

    private struct Plan {
        let sizes: [CGSize]
        let rows: [Row]
    }

    func sizeThatFits(proposal: ProposedViewSize,
                      subviews: Subviews,
                      cache: inout Void) -> CGSize {
        let plan = arrange(subviews: subviews, maxWidth: proposal.width ?? .infinity)
        return CGSize(
            // Offered a real width, the container takes it, which is what
            // lets each row centre inside the full column. Unproposed, it
            // reports the single unbroken row it just built.
            width: proposal.width ?? (plan.rows.map(\.width).max() ?? 0),
            height: totalHeight(plan.rows)
        )
    }

    func placeSubviews(in bounds: CGRect,
                       proposal: ProposedViewSize,
                       subviews: Subviews,
                       cache: inout Void) {
        let plan = arrange(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in plan.rows {
            // Centre the row, then walk it right to left so the ayah's first
            // word sits at the right edge, as Arabic reads.
            var x = bounds.minX + (bounds.width + row.width) / 2
            for index in row.indices {
                x -= plan.sizes[index].width
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(plan.sizes[index])
                )
            }
            y += row.height + lineSpacing
        }
    }

    /// Wraps the words into rows no wider than `maxWidth`. Widths come from
    /// the subviews themselves, so the wrap always matches what is drawn.
    private func arrange(subviews: Subviews, maxWidth: CGFloat) -> Plan {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var rows: [Row] = []
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0

        for index in sizes.indices {
            let size = sizes[index]
            if !indices.isEmpty && width + size.width > maxWidth {
                rows.append(Row(indices: indices, width: width, height: height))
                indices = []
                width = 0
                height = 0
            }
            indices.append(index)
            width += size.width
            height = max(height, size.height)
        }
        if !indices.isEmpty {
            rows.append(Row(indices: indices, width: width, height: height))
        }
        return Plan(sizes: sizes, rows: rows)
    }

    private func totalHeight(_ rows: [Row]) -> CGFloat {
        guard !rows.isEmpty else { return 0 }
        return rows.reduce(0) { $0 + $1.height } + CGFloat(rows.count - 1) * lineSpacing
    }
}
