import QuranCore
import SwiftUI

/// Now Playing — full-screen player (V85 layout).
///
/// Follows the supplied reference: a warm blurred photograph fills the
/// display, the date and time sit centred at the top, the reciter's artwork
/// is a large rounded square, and every control lives in one frosted light
/// card below it — title and reciter with the waveform glyph, elapsed /
/// seek / remaining, previous / play-pause / next with the audio-route
/// glyph, and the system volume row.
///
/// The old cards' destinations and the playback options stay reachable from
/// the card's long-press menu, so the redesign does not remove a feature.
/// Swipe down closes the player, the reverse of its grow-from-the-pill
/// presentation; VoiceOver gets the standard escape action too.
struct NowPlayingView: View {
    @ObservedObject var env: AppEnvironment

    /// Whether this view draws its own full-bleed backdrop.
    ///
    /// The custom presentation draws the backdrop itself so it can grow that
    /// surface out of the pill's thumbnail. When it owns the screen, it
    /// passes `false` and supplies the identical backdrop behind this view.
    var showsHero = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var volume = SystemVolumeModel()
    @State private var dragProgress: Double?

    private var engine: PlaybackEngine { env.engine }

    private static let headerFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm EEE d MMM"
        return formatter
    }()

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if showsHero {
                    NowPlayingBackdrop(reciterID: engine.reciterID ?? 0)
                        .equatable()
                        .ignoresSafeArea()
                }

                ScrollView(.vertical) {
                    column
                        .padding(.horizontal, Theme.nowPlayingSideInset)
                        .padding(.bottom, Theme.spacingSm)
                        // Same scroll contract the old screen used: `idealHeight`
                        // replaces the nil proposal so the flexible spacers
                        // stretch to the viewport when everything fits, and the
                        // column scrolls only when it genuinely needs more.
                        .frame(minHeight: proxy.size.height,
                               idealHeight: proxy.size.height,
                               alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)

                // Hidden host for the system volume view; not visible, not
                // tappable, only present so MPVolumeView can forward writes.
                SystemVolumeHost(view: volume.sliderHost)
                    .frame(width: 20, height: 20)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(dismissGesture)
        }
        .preferredColorScheme(.dark)
        .accessibilityAction(.escape) { env.closeNowPlaying() }
        .sheet(isPresented: readingBinding) {
            ReadingView(env: env)
                .presentationBackground(Theme.bgPrimary)
        }
    }

    /// `isReading` is `private(set)` on the environment — presentation state
    /// changes only through `openReading`/`closeReading`, so the sheet's
    /// binding is written by hand rather than as `$env.isReading`.
    private var readingBinding: Binding<Bool> {
        Binding(
            get: { env.isReading },
            set: { isShowing in if !isShowing { env.closeReading() } }
        )
    }

    // MARK: - Column

    /// Header, artwork and control card. The two equal spacers share the
    /// surplus height on tall phones above and below the artwork-and-card
    /// group, so the group stays centred in the space between the header and
    /// the bottom inset instead of pooling into one gap; the card itself sits
    /// a fixed beat under the artwork. Everything collapses to its minimum on
    /// short phones.
    private var column: some View {
        VStack(spacing: 0) {
            dateHeader
                .padding(.top, Theme.spacingSection)
            Spacer(minLength: Theme.spacingMd)
            NowPlayingArtwork(reciterID: engine.reciterID ?? 0)
            playerCard
                .padding(.top, Theme.spacingSection)
            Spacer(minLength: Theme.spacingMd)
        }
    }

    private var dateHeader: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(Self.headerFormatter.string(from: context.date))
                .font(Theme.nowPlayingHeader)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    // MARK: - Card

    private var playerCard: some View {
        NowPlayingCard {
            VStack(spacing: 0) {
                titleBlock
                progressRow
                    .padding(.top, Theme.spacingXs)
                transportRow
                    .padding(.top, Theme.spacingXs)
                volumeRow
                    .padding(.top, Theme.spacingXs)
                if let message = engine.errorMessage {
                    retryRow(message)
                        .padding(.top, Theme.spacingMd)
                }
            }
        }
        .contextMenu { playerMenu }
        .onChange(of: engine.chapter) { _, _ in dragProgress = nil }
    }

    private var titleBlock: some View {
        ZStack {
            VStack(spacing: 2) {
                Text(primaryTitle)
                    .font(Theme.nowPlayingTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(primaryReciter)
                    .font(Theme.nowPlayingReciter)
                    .foregroundStyle(Theme.nowPlayingSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            // Keeps a long title clear of the waveform glyph rather than
            // letting the two collide on the trailing edge.
            .padding(.horizontal, Theme.nowPlayingWaveformSize + Theme.spacingMd)
            .accessibilityElement(children: .combine)

            HStack {
                Spacer(minLength: 0)
                Image(systemName: "waveform")
                    .font(.system(size: Theme.nowPlayingWaveformSize, weight: .medium))
                    .foregroundStyle(Theme.nowPlayingIconMuted)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var primaryTitle: String {
        engine.podcastTitle ?? engine.currentSurah?.nameSimple ?? ""
    }

    private var primaryReciter: String {
        engine.podcastTitle != nil
            ? "Sheikh Al Shaarawy"
            : (engine.currentReciter?.displayName ?? "")
    }

    // MARK: - Progress

    private var displayedMs: Int {
        guard let dragProgress, engine.durationMs > 0 else { return engine.positionMs }
        return Int(dragProgress * Double(engine.durationMs))
    }

    private var remainingLabel: String {
        guard engine.durationMs > 0 else { return "--:--" }
        return "-" + TimeFormat.clock(ms: max(engine.durationMs - displayedMs, 0))
    }

    private var progressRow: some View {
        HStack(spacing: Theme.spacingSm) {
            Text(TimeFormat.clock(ms: displayedMs))
                .font(Theme.nowPlayingTime)
                .foregroundStyle(Theme.nowPlayingSecondary)
                .monospacedDigit()
            ThinSlider(
                value: dragProgress ?? engine.progress,
                isEnabled: engine.durationMs > 0,
                label: "Playback position",
                onChange: { dragProgress = $0 },
                onCommit: { value in
                    // `scrub` publishes the target synchronously, so clearing
                    // the drag value here cannot flash back to the old spot.
                    engine.scrub(toProgress: value)
                    dragProgress = nil
                }
            )
            Text(remainingLabel)
                .font(Theme.nowPlayingTime)
                .foregroundStyle(Theme.nowPlayingSecondary)
                .monospacedDigit()
                .frame(minWidth: Theme.nowPlayingRemainingWidth, alignment: .trailing)
        }
    }

    // MARK: - Transport

    private var transportRow: some View {
        ZStack {
            HStack(spacing: Theme.nowPlayingTransportGap) {
                skipButton(systemImage: "backward.fill", label: "Previous surah") {
                    engine.skipToPrevious()
                }
                playButton
                skipButton(systemImage: "forward.fill", label: "Next surah") {
                    engine.skipToNext()
                }
            }
            HStack {
                sleepTimerButton
                Spacer(minLength: 0)
                AudioRouteButton()
            }
        }
        .frame(height: Theme.nowPlayingControlHeight)
    }

    /// Mirrors the audio-route glyph across the transport row: sleep timer is
    /// now one tap away instead of living only in the card's long-press menu.
    /// Same 44pt hit area and 20pt glyph weight as the route button; the
    /// glyph turns solid white while a timer is armed.
    private var sleepTimerButton: some View {
        Menu {
            sleepMenuContent
        } label: {
            Image(systemName: "timer")
                .font(.system(size: Theme.nowPlayingRouteGlyphSize, weight: .medium))
                .foregroundStyle(
                    engine.sleepRemainingMs != nil
                        ? Theme.textPrimary
                        : Theme.nowPlayingRouteGlyph
                )
                .frame(width: Theme.nowPlayingControlHit, height: Theme.nowPlayingControlHit)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Sleep timer")
    }

    private func skipButton(
        systemImage: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        CircleControl(
            systemImage: systemImage,
            diameter: Theme.nowPlayingControlHit,
            usesGlass: false,
            showsDisc: false,
            glyphSize: Theme.nowPlayingSkipGlyph,
            usesNativeInteraction: false,
            label: label,
            action: action
        )
    }

    private var playButton: some View {
        CircleControl(
            systemImage: engine.isPlaying ? "pause.fill" : "play.fill",
            diameter: Theme.nowPlayingPlayHit,
            emphasized: true,
            // Buffering is still the playing intent: the tap available to the
            // user is the one that stops it.
            isBusy: engine.isBuffering,
            usesGlass: false,
            showsDisc: false,
            glyphSize: Theme.nowPlayingPlayGlyph,
            usesNativeInteraction: false,
            label: engine.isPlaying || engine.isBuffering ? "Pause" : "Play"
        ) {
            engine.togglePlayPause()
        }
        // The same symbol replace the mini-player pill uses, so the two play
        // controls animate as one component.
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.18),
            value: engine.isPlaying
        )
    }

    // MARK: - Volume

    private var volumeRow: some View {
        HStack(spacing: Theme.spacingSm) {
            Image(systemName: "speaker.fill")
                .font(.system(size: Theme.nowPlayingVolumeGlyph, weight: .regular))
                .foregroundStyle(Theme.nowPlayingIconMuted)
                .accessibilityHidden(true)
            ThinSlider(
                value: volume.volume,
                label: "Volume",
                onChange: { volume.set($0) }
            )
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: Theme.nowPlayingVolumeGlyph, weight: .regular))
                .foregroundStyle(Theme.nowPlayingIconMuted)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Dismiss Gesture

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: Theme.edgeSwipeZone, coordinateSpace: .local)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                // Left-edge swipe behaves like the back gesture everywhere
                // else in the app; a downward pull keeps closing the player.
                let fromLeftEdge = value.startLocation.x <= Theme.edgeSwipeZone
                    && dx > Theme.edgeSwipeTravel
                    && dx > abs(dy) * 1.4
                let downward = dy > Theme.edgeSwipeTravel
                    && dy > abs(dx) * 1.4
                guard fromLeftEdge || downward else { return }
                env.closeNowPlaying()
            }
    }

    // MARK: - Long-press menu

    /// Everything the old visible nav and cards offered, one long press away.
    /// Reading opens the same single Synced Text sheet; closing the player is
    /// also here for anyone who does not discover the swipe.
    @ViewBuilder
    private var playerMenu: some View {
        Button {
            env.openReading()
        } label: {
            Label("Open synced text", systemImage: "doc.text")
        }
        Button {
            env.openReading()
        } label: {
            Label("Open meaning and tafsir", systemImage: "bubble.left.and.text.bubble.right")
        }
        Divider()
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
        Divider()
        Button("Close player", role: .destructive) {
            env.closeNowPlaying()
        }
    }

    /// The same five spans Home offers, in the player. Reaching the timer
    /// without leaving the player is the point; the values are not redefined
    /// here, because a second copy would eventually drift.
    private var sleepMenu: some View {
        Menu("Sleep timer") { sleepMenuContent }
    }

    /// Shared between the long-press menu and the transport-row button so
    /// the two entry points can never drift apart.
    @ViewBuilder
    private var sleepMenuContent: some View {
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

    // MARK: - Inline retry (spec §10)

    private func retryRow(_ message: String) -> some View {
        HStack(spacing: Theme.spacingSm) {
            Image(systemName: "exclamationmark.circle")
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.nowPlayingSecondary)
            Text(message)
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.nowPlayingSecondary)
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
}
