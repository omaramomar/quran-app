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

    /// Whether this view draws its own full-bleed portrait.
    ///
    /// The custom presentation draws the hero itself so it can grow that
    /// portrait out of the pill's thumbnail. When it owns the screen, it
    /// passes `false` and supplies the identical hero behind this view; the
    /// rest of the layout is unchanged either way.
    var showsHero = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            // The column is deliberately taller than the viewport. That is
            // what makes the lower cards reachable only by scrolling and
            // keeps the transport low on the screen on every device.
            let contentHeight = columnHeight + max(200, columnHeight * 0.28)

            ZStack(alignment: .top) {
                if showsHero {
                    NowPlayingHero(reciterID: engine.reciterID ?? 0)
                        .ignoresSafeArea()
                }

                VStack(spacing: 0) {
                    // Pinned, not part of the scroll content. The previous
                    // layout put it inside the same flexible column as
                    // everything else, so when the column's intrinsic height
                    // exceeded the screen SwiftUI centred the overflow and
                    // pushed this row up under the status bar — taking the
                    // only exit from the player with it, which is how users
                    // got trapped.
                    topNav

                    ScrollView(.vertical) {
                        column(height: columnHeight, minimumHeight: contentHeight)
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
                            .frame(minHeight: contentHeight,
                                   idealHeight: contentHeight,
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
        .background {
            if showsHero {
                Theme.bgPrimary
            }
        }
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
    private func column(height: CGFloat, minimumHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: Theme.spacingMd)
            // A real minimum, not a flexible spacer: the scrubber and title
            // belong low on the screen, with the surah name immediately above
            // the transport.
            Spacer(minLength: max(Theme.spacingScreen, height * 0.35))
            scrubberBlock
            header
                .padding(.top, Theme.spacingSm)
            controls
                .padding(.top, Theme.spacingSm)
            if let message = engine.errorMessage {
                retryRow(message)
                    .padding(.top, Theme.spacingMd)
            }
            // A fixed gap, not a Spacer: a flexible spacer absorbs the
            // surplus height of the scroll column and pushes the cards
            // down no matter what minimum is set.
            Color.clear.frame(height: Theme.spacingMd)
            cards
        }
    }

    // MARK: - Top navigation (overlay)

    private var topNav: some View {
        HStack {
            CircleControl(systemImage: "chevron.left", label: "Close") {
                // Closes through the environment rather than `dismiss()`:
                // `RootView` owns presentation, so there is no view-local
                // presentation to dismiss and no state can survive it.
                // Playback is untouched — the engine is not part of
                // presentation, which is why closing Now Playing leaves the
                // recitation running behind the mini-player.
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
            sleepMenu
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

    /// The same five spans Home offers, in the player. Reaching the timer
    /// without leaving the player is the point; the values are not redefined
    /// here, because a second copy would eventually drift.
    ///
    /// Tapping a span always arms it, even when it is already armed — that
    /// resets the countdown, which is what a duration picker usually means.
    /// Cancelling has its own row, and only appears while a timer is actually
    /// running.
    private var sleepMenu: some View {
        Menu("Sleep timer") {
            ForEach(PlaybackRules.sleepDurations) { option in
                Button {
                    env.startSleep(minutes: option.minutes)
                } label: {
                    if isSleepArmed(minutes: option.minutes) {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
            if engine.sleepRemainingMs != nil {
                Divider()
                Button("Cancel timer", role: .destructive) {
                    env.cancelSleep()
                }
            }
        }
    }

    /// Settings are what survives a relaunch; the engine is what is armed
    /// *now*, and a timer that expired on its own clears only the engine.
    /// Requiring both keeps the checkmark off a countdown that is no longer
    /// running — the rule Home's chips already use.
    private func isSleepArmed(minutes: Int) -> Bool {
        engine.sleepRemainingMs != nil && env.settings.sleepMinutes == minutes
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
            Text(engine.podcastTitle ?? engine.currentSurah?.nameSimple ?? "")
                .font(Theme.nowPlayingTitle)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
            Text(engine.podcastTitle != nil
                 ? "Sheikh Al Shaarawy"
                 : (engine.currentReciter?.displayName ?? ""))
                .font(Theme.nowPlayingReciter)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
        }
        // Wraps rather than truncates: both names are content the listener is
        // using to confirm what is playing, and a two-line cap keeps a long
        // name from pushing the transport down the screen.
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Scrubber

    private var scrubberBlock: some View {
        // `.id(chapter)`: a new surah invalidates any drag that was in flight,
        // so a slow drag across a track change cannot keep showing the old
        // track's position.
        PositionScrubber(
            positionMs: engine.positionMs,
            durationMs: engine.durationMs,
            progress: engine.progress,
            onCommit: { engine.scrub(toProgress: $0) }
        )
        .id(engine.chapter)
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

    private var playControl: some View {
        CircleControl(
            systemImage: engine.isPlaying ? "pause.fill" : "play.fill",
            diameter: Theme.playDiameter,
            emphasized: true,
            isBusy: engine.isBuffering,
            // Buffering is still the playing intent: the tap available to the
            // user is the one that stops it.
            label: engine.isPlaying || engine.isBuffering ? "Pause" : "Play"
        ) {
            engine.togglePlayPause()
        }
        // The same symbol replace the pill's play control uses. This is the
        // largest transport in the app, and leaving it on an instant swap while
        // the pill animates would read as two different controls.
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.18),
            value: engine.isPlaying
        )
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

/// The scrubber and its two time labels.
///
/// The drag value is `@State` here rather than on `NowPlayingView` so a gesture
/// running at display rate invalidates this row alone. Held on the screen's
/// root, every touch event re-evaluated the hero, both glass cards and the
/// translation preview — which slices the translation text.
private struct PositionScrubber: View {
    let positionMs: Int
    let durationMs: Int
    let progress: Double
    let onCommit: (Double) -> Void

    @State private var dragProgress: Double?

    /// The drag's value while one is live, the engine's otherwise.
    private var displayedMs: Int {
        guard let dragProgress, durationMs > 0 else { return positionMs }
        return Int(dragProgress * Double(durationMs))
    }

    var body: some View {
        VStack(spacing: Theme.spacingSm) {
            DualWeightScrubber(
                progress: dragProgress ?? progress,
                onScrub: { dragProgress = $0 },
                onCommit: { value in
                    // `seek` publishes the target synchronously, so clearing
                    // the local value here cannot flash back to the old
                    // position before the audio catches up.
                    onCommit(value)
                    dragProgress = nil
                }
            )
            // Nothing to scrub until the item reports a duration: the thumb
            // would follow the finger and snap back, because `scrub` returns
            // early without one.
            .allowsHitTesting(durationMs > 0)
            .accessibilityHidden(durationMs == 0)

            HStack {
                Text(TimeFormat.clock(ms: displayedMs))
                Spacer()
                // No invented duration: until the item reports one, say so
                // rather than printing 0:00 for a surah that runs 40 minutes.
                Text(durationMs > 0 ? TimeFormat.clock(ms: durationMs) : "--:--")
            }
            .font(Theme.timestamp)
            .foregroundStyle(Theme.textPrimary)
            .monospacedDigit()
        }
    }
}
