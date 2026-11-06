import QuranCore
import SwiftUI

/// Now Playing (spec §6).
///
/// The reciter hero runs full bleed behind everything, with the vignette
/// covering the bottom half so the controls and the two glass cards sit on a
/// brown-to-black fade rather than on raw photography.
///
/// Both cards' pill buttons (`Open synced text`, `Open meaning and tafsir`)
/// open Synced Text (§7) as a sheet. Both pills open the same screen
/// deliberately: §4's inventory lists exactly one reading screen, and §2.3
/// records that tafsir content does not exist — so it shows translation and
/// does not pretend otherwise, which is what keeps card 2's promise true.
struct NowPlayingView: View {
    @ObservedObject var env: AppEnvironment

    private var engine: PlaybackEngine { env.engine }

    /// Height the pinned nav row occupies: one control plus its vertical
    /// padding. Derived from the tokens that draw it rather than measured, so
    /// the scroll viewport below it is correct on the first layout pass and
    /// does not jump once.
    private var navHeight: CGFloat { Theme.controlDiameter + Theme.spacingSm * 2 }

    var body: some View {
        GeometryReader { proxy in
            // The column is asked to *fill* the viewport when it fits and to
            // grow past it when it does not. Everything below the nav is
            // therefore inside one scroll view: on a 6.9" phone nothing
            // scrolls (the spacers absorb the surplus and it looks exactly
            // as designed), and on a short screen — or with the error row,
            // or any larger type later — the content scrolls instead of
            // overflowing the screen.
            let columnHeight = max(proxy.size.height - navHeight, 0)

            ZStack(alignment: .top) {
                NowPlayingHero(reciterID: engine.reciterID ?? 0)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    // Pinned, not part of the scroll content. The previous
                    // layout put it inside the same flexible column as
                    // everything else, so when the column's intrinsic height
                    // exceeded the screen SwiftUI centred the overflow and
                    // pushed this row up under the status bar — taking the
                    // only exit from a `fullScreenCover` with it, which is
                    // how users got trapped.
                    topNav

                    ScrollView(.vertical) {
                        column
                            .padding(.horizontal, Theme.spacingScreen)
                            .padding(.bottom, Theme.spacingScreen)
                            // `idealHeight` is the load-bearing half: a scroll
                            // view proposes `nil`, and under a nil proposal a
                            // flexible frame with only `minHeight` grows the
                            // frame but still hands `nil` to its child — the
                            // spacers would collapse and the whole column
                            // would sit top-aligned with a dead band below the
                            // cards. Supplying the ideal replaces that nil with
                            // the viewport height, so the VStack is stretched
                            // and the spacers distribute exactly as before. If
                            // the column legitimately needs more (error row,
                            // short screen), the VStack reports its own taller
                            // height and the scroll view scrolls.
                            .frame(minHeight: columnHeight,
                                   idealHeight: columnHeight,
                                   alignment: .top)
                    }
                    // No rubber-banding when the whole column already fits:
                    // a static screen should not move under the finger.
                    // Indicators stay at the system default — they only appear
                    // while scrolling, so a screen that fits looks untouched,
                    // and a screen that does not (short device, error row) says
                    // so instead of silently clipping at the fold.
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .background(Theme.bgPrimary)
        .preferredColorScheme(.dark)
        .sheet(isPresented: readingBinding) {
            ReadingView(env: env)
                .presentationBackground(Theme.bgPrimary)
        }
    }

    /// `isReading` is `private(set)` on the environment — presentation state
    /// changes only through `openReading`/`closeReading`, so the sheet's
    /// binding is written by hand rather than as `$env.isReading`, which
    /// could not be formed against a private setter anyway.
    private var readingBinding: Binding<Bool> {
        Binding(
            get: { env.isReading },
            set: { isShowing in if !isShowing { env.closeReading() } }
        )
    }

    // MARK: - Content column

    /// Everything that is allowed to scroll: title, scrubber, transport,
    /// retry row, cards. The nav deliberately is not in here.
    ///
    /// The three spacers are the original vertical rhythm, unchanged: on a
    /// screen with room to spare the column is stretched to the viewport and
    /// they absorb the surplus, so the screen still composes exactly as it did
    /// when the nav shared this stack. When the column does not fit they
    /// collapse to their minimums and the scroll view takes over — which is
    /// the whole difference from the old layout.
    private var column: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Theme.spacingMd)
            header
            Spacer(minLength: Theme.spacingScreen)
            scrubberBlock
            controls
                .padding(.top, Theme.spacingSection)
            if let message = engine.errorMessage {
                retryRow(message)
                    .padding(.top, Theme.spacingMd)
            }
            Spacer(minLength: Theme.spacingScreen)
            cards
        }
    }

    // MARK: - Top navigation (overlay)

    private var topNav: some View {
        HStack {
            CircleControl(systemImage: "chevron.left", label: "Close") {
                // Closes through the environment rather than `dismiss()`: the
                // cover is an item binding there, so presentation has a single
                // owner and no state can survive the dismissal. Playback is
                // untouched — the engine is not part of presentation, which is
                // why closing Now Playing leaves the recitation running behind
                // the mini-player.
                env.closeNowPlaying()
            }
            .glassDisc()
            Spacer()
            moreMenu
                .glassDisc()
        }
        .padding(.horizontal, Theme.spacingScreen)
        .padding(.vertical, Theme.spacingSm)
    }

    private var moreMenu: some View {
        Menu {
            Menu("Playback speed") {
                ForEach(PlaybackRules.rates, id: \.self) { rate in
                    Button {
                        env.update { $0.rate = rate }
                    } label: {
                        if engine.rate == rate {
                            Label(PlaybackRules.rateLabel(rate), systemImage: "checkmark")
                        } else {
                            Text(PlaybackRules.rateLabel(rate))
                        }
                    }
                }
            }
            downloadMenuItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: Theme.controlDiameter * 0.4, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: Theme.controlDiameter, height: Theme.controlDiameter)
                .background(Circle().fill(Theme.iconBackground))
                .contentShape(Circle())
        }
        .accessibilityLabel("More options")
    }

    @ViewBuilder
    private var downloadMenuItems: some View {
        let reciter = engine.reciterID ?? 0
        let chapter = engine.chapter ?? 0
        switch env.downloads.state(reciter: reciter, chapter: chapter) {
        case .notDownloaded, .failed:
            Button("Download this surah") {
                env.downloads.enqueue(reciter: reciter, chapter: chapter)
            }
        case .queued, .downloading:
            Button("Cancel download", role: .destructive) {
                env.downloads.cancel(reciter: reciter, chapter: chapter)
            }
        case .downloaded:
            Button("Remove download", role: .destructive) {
                env.downloads.remove(reciter: reciter, chapter: chapter)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 4) {
            Text(engine.currentSurah?.nameSimple ?? "")
                .font(Theme.nowPlayingTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(engine.currentReciter?.displayName ?? "")
                .font(Theme.nowPlayingReciter)
                .foregroundStyle(Theme.textPrimary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Scrubber

    private var scrubberBlock: some View {
        VStack(spacing: Theme.spacingSm) {
            DualWeightScrubber(
                progress: engine.progress,
                onScrub: { _ in },
                onCommit: { env.engine.scrub(toProgress: $0) }
            )
            HStack {
                Text(TimeFormat.clock(ms: engine.positionMs))
                Spacer()
                Text(TimeFormat.clock(ms: engine.durationMs))
            }
            .font(Theme.timestamp)
            .foregroundStyle(Theme.textPrimary)
        }
    }

    // MARK: - Controls (spec §6)

    private var controls: some View {
        HStack(spacing: 0) {
            CircleControl(systemImage: "backward.end.fill", label: "Previous surah") {
                engine.skipToPrevious()
            }
            .frame(maxWidth: Theme.controlDiameter + 24)

            CircleControl(systemImage: "gobackward.15", label: "Back 15 seconds") {
                engine.rewind15()
            }
            .frame(maxWidth: Theme.controlDiameter + 24)

            playControl
                .frame(maxWidth: Theme.playDiameter + 24)

            CircleControl(systemImage: "repeat",
                          active: engine.repeatMode != .off,
                          label: "Repeat this surah") {
                env.toggleRepeat()
            }
            .frame(maxWidth: Theme.controlDiameter + 24)

            CircleControl(systemImage: "forward.end.fill", label: "Next surah") {
                engine.skipToNext()
            }
            .frame(maxWidth: Theme.controlDiameter + 24)
        }
        .frame(maxWidth: 440)
    }

    @ViewBuilder
    private var playControl: some View {
        if engine.isBuffering && engine.isPlaying {
            ProgressView()
                .tint(Theme.accent)
                .frame(width: Theme.playDiameter, height: Theme.playDiameter)
                .accessibilityLabel("Buffering")
        } else {
            CircleControl(
                systemImage: engine.isPlaying ? "pause.fill" : "play.fill",
                diameter: Theme.playDiameter,
                emphasized: true,
                label: engine.isPlaying ? "Pause" : "Play"
            ) {
                engine.togglePlayPause()
            }
        }
    }

    // MARK: - Inline retry (spec §10)

    private func retryRow(_ message: String) -> some View {
        HStack(spacing: Theme.spacingSm) {
            Image(systemName: "exclamationmark.circle")
                // This glyph runs inline with the message, so it takes the
                // message's type rather than carrying its own size — a status
                // icon beside 13pt prose is not a separate icon role.
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
            Text(message)
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: Theme.spacingSm)
            Button("Retry") {
                engine.retry()
            }
            .font(Theme.cardTitle)
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, Theme.pillInset)
            .padding(.vertical, Theme.spacingSm)
            .frame(minHeight: 44)
            .background(Capsule(style: .continuous).fill(Theme.pillBackground))
        }
        .padding(.horizontal, Theme.pillInset)
        .padding(.vertical, Theme.spacingSm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(Theme.bgCard)
        )
    }

    // MARK: - Cards (spec §6)

    private var cards: some View {
        VStack(spacing: Theme.spacingMd) {
            recitationCard
            meaningCard
        }
    }

    private var recitationCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.spacingMd) {
                HStack(spacing: Theme.spacingMd) {
                    cardIcon("doc.text")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quran text recitation")
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text("Synced with the current recitation")
                            .font(Theme.cardSubtitle)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }

                openReadingPill(title: "Open synced text")
            }
        }
    }

    private var meaningCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.spacingMd) {
                VStack(alignment: .leading, spacing: Theme.spacingSm) {
                    HStack(spacing: Theme.spacingMd) {
                        cardIcon("bubble.left.and.text.bubble.right")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Meaning and Tafsir")
                                .font(Theme.cardTitle)
                                .foregroundStyle(Theme.textPrimary)
                            Text(meaningSubtitle)
                                .font(Theme.cardSubtitle)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }

                    if !translationPreview.isEmpty {
                        Text(translationPreview)
                            .font(Theme.translation)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("\(translationLines.count) meaning verses available")
                        .font(Theme.timestamp)
                        .foregroundStyle(Theme.textSecondary)
                }

                openReadingPill(title: "Open meaning and tafsir")
            }
        }
    }

    /// §6 spells both pills out verbatim and points them at the same
    /// destination — one reading screen, carrying the translation under each
    /// ayah. `PillLabel` draws the chevron because these are rows that go
    /// somewhere but carry no leading icon of their own.
    private func openReadingPill(title: String) -> some View {
        Button {
            env.openReading()
        } label: {
            PillLabel(title: title, showsChevron: true)
        }
    }

    private func cardIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: Theme.cardIconSize, weight: .regular))
            .foregroundStyle(Theme.textPrimary)
            .frame(width: 26, alignment: .leading)
    }

    // MARK: - Translation preview

    private var translationLines: [String] {
        guard let chapter = engine.chapter else { return [] }
        return env.loader.translation(chapter: chapter)
    }

    private var meaningSubtitle: String {
        guard let surah = engine.currentSurah else { return "" }
        return "\(surah.nameSimple) • \(surah.versesCount) verses"
    }

    /// Two or three lines starting at the ayah being played, so the preview
    /// tracks the recitation instead of being a fixed sample.
    private var translationPreview: String {
        let lines = translationLines
        guard !lines.isEmpty else { return "" }
        let start = min(max(engine.currentAyah - 1, 0), lines.count - 1)
        let end = min(start + 2, lines.count)
        return lines[start..<end].joined(separator: " ")
    }

}
