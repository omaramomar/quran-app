import QuranCore
import SwiftUI

/// Home's "Playback Settings": choose a starting verse, an ending verse and a
/// reciter, then play exactly that stretch of the Quran. Surah and ayah are
/// typed or stepped directly — no 300-row menus to scroll through.
struct PlaybackRangeView: View {
    @ObservedObject var env: AppEnvironment

    @State private var startChapter: Int
    @State private var startAyah: Int
    @State private var endChapter: Int
    @State private var endAyah: Int
    @State private var reciterID: Int
    @State private var startChapterText: String
    @State private var startAyahText: String
    @State private var endChapterText: String
    @State private var endAyahText: String

    init(env: AppEnvironment) {
        self.env = env
        let chapter = env.settings.resumeChapter
        let ayahCount = env.loader.surah(chapter)?.versesCount ?? 1
        _startChapter = State(initialValue: chapter)
        _startAyah = State(initialValue: 1)
        _endChapter = State(initialValue: chapter)
        _endAyah = State(initialValue: ayahCount)
        _reciterID = State(initialValue: env.loader.reciter(97) != nil ? 97 : env.settings.reciterID)
        _startChapterText = State(initialValue: "\(chapter)")
        _startAyahText = State(initialValue: "1")
        _endChapterText = State(initialValue: "\(chapter)")
        _endAyahText = State(initialValue: "\(ayahCount)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.homeItemGap) {
            Text("Playback Settings")
                .font(Theme.nowPlayingTitle)
                .foregroundStyle(Theme.textPrimary)

            Text("Select Range")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)

            verseBlock(
                title: "Starting Verse",
                chapterText: $startChapterText,
                ayahText: $startAyahText,
                chapter: startChapter,
                ayah: startAyah,
                isStart: true
            )
            verseBlock(
                title: "Ending Verse",
                chapterText: $endChapterText,
                ayahText: $endAyahText,
                chapter: endChapter,
                ayah: endAyah,
                isStart: false
            )

            Text("Reciter")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.spacingSm)

            reciterMenu
            playRangeRow
        }
    }

    private func verseBlock(
        title: String,
        chapterText: Binding<String>,
        ayahText: Binding<String>,
        chapter: Int,
        ayah: Int,
        isStart: Bool
    ) -> some View {
        let ayahCount = env.loader.surah(chapter)?.versesCount ?? 1
        return VStack(alignment: .leading, spacing: Theme.spacingSm) {
            HStack(spacing: Theme.spacingSm) {
                Text(title)
                    .font(Theme.homePrimary)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text(env.loader.surah(chapter)?.nameSimple ?? "")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            HStack(spacing: Theme.spacingSm) {
                VerseStepper(
                    title: "Surah",
                    text: chapterText,
                    lower: 1,
                    upper: env.loader.chapters.count,
                    step: 1,
                    onChange: { value in
                        if isStart { setStart(chapter: value) } else { setEnd(chapter: value) }
                    },
                    onCommit: {
                        if isStart { normalizeStartText() } else { normalizeEndText() }
                    }
                )
                VerseStepper(
                    title: "Ayah",
                    text: ayahText,
                    lower: 1,
                    upper: ayahCount,
                    step: 1,
                    onChange: { value in
                        if isStart { setStart(ayah: value) } else { setEnd(ayah: value) }
                    },
                    onCommit: {
                        if isStart { normalizeStartText() } else { normalizeEndText() }
                    }
                )
            }
        }
        .padding(Theme.spacingMd)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.rangeFieldBorder, lineWidth: 1)
        )
    }

    private var reciterMenu: some View {
        Menu {
            ForEach(playableReciters, id: \.id) { option in
                if option.id == reciterID {
                    Label(option.displayName, systemImage: "checkmark")
                } else {
                    Text(option.displayName)
                }
            }
        } label: {
            HStack(spacing: Theme.spacingSm) {
                Text("Reciter")
                    .font(Theme.homePrimary)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: Theme.spacingSm)
                Text(env.loader.reciter(reciterID)?.displayName ?? "")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(Theme.homeSecondary.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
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
    }

    /// Only reciters with bundled timing maps can honour an exact ayah range.
    private var playableReciters: [Reciter] {
        env.loader.reciters.filter {
            env.loader.timings(reciter: $0.id, chapter: 1) != nil
        }
    }

    private var playRangeRow: some View {
        Button {
            env.play(
                range: PlaybackRange(
                    startChapter: startChapter,
                    startAyah: startAyah,
                    endChapter: endChapter,
                    endAyah: endAyah
                ),
                reciter: reciterID
            )
        } label: {
            HStack(spacing: Theme.spacingSm) {
                Image(systemName: "play.fill")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textPrimary)
                Text("Play range")
                    .font(Theme.homePrimary)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("\(startChapter):\(startAyah) – \(endChapter):\(endAyah)")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: Theme.homeRowHeight, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Play from \(env.loader.surah(startChapter)?.nameSimple ?? "") \(startChapter):\(startAyah) "
            + "to \(env.loader.surah(endChapter)?.nameSimple ?? "") \(endChapter):\(endAyah)"
        )
    }

    private func setStart(chapter: Int? = nil, ayah: Int? = nil) {
        if let chapter {
            startChapter = min(env.loader.chapters.count, max(1, chapter))
            startChapterText = "\(startChapter)"
            let count = env.loader.surah(startChapter)?.versesCount ?? 1
            startAyah = min(max(1, startAyah), count)
            startAyahText = "\(startAyah)"
        }
        if let ayah {
            let count = env.loader.surah(startChapter)?.versesCount ?? 1
            startAyah = min(max(1, ayah), count)
            startAyahText = "\(startAyah)"
        }
        enforceOrder(changedStart: true)
    }

    private func setEnd(chapter: Int? = nil, ayah: Int? = nil) {
        if let chapter {
            endChapter = min(env.loader.chapters.count, max(1, chapter))
            endChapterText = "\(endChapter)"
            let count = env.loader.surah(endChapter)?.versesCount ?? 1
            endAyah = min(max(1, endAyah), count)
            endAyahText = "\(endAyah)"
        }
        if let ayah {
            let count = env.loader.surah(endChapter)?.versesCount ?? 1
            endAyah = min(max(1, ayah), count)
            endAyahText = "\(endAyah)"
        }
        enforceOrder(changedStart: false)
    }

    private func normalizeStartText() {
        startChapterText = "\(startChapter)"
        startAyahText = "\(startAyah)"
    }

    private func normalizeEndText() {
        endChapterText = "\(endChapter)"
        endAyahText = "\(endAyah)"
    }

    /// Keep the range ordered without disabling either control: moving one end
    /// past the other carries the opposite end along with it.
    private func enforceOrder(changedStart: Bool) {
        let startBeforeEnd = startChapter < endChapter
            || (startChapter == endChapter && startAyah <= endAyah)
        guard !startBeforeEnd else { return }
        if changedStart {
            endChapter = startChapter
            endAyah = startAyah
            endChapterText = "\(endChapter)"
            endAyahText = "\(endAyah)"
        } else {
            startChapter = endChapter
            startAyah = endAyah
            startChapterText = "\(startChapter)"
            startAyahText = "\(startAyah)"
        }
    }
}

/// A compact numeric field with `-` / `+` buttons for instant surah or ayah
/// entry, plus direct typing on the number pad.
private struct VerseStepper: View {
    let title: String
    @Binding var text: String
    let lower: Int
    let upper: Int
    let step: Int
    let onChange: (Int) -> Void
    let onCommit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacingXs) {
            Text(title)
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: Theme.spacingXs) {
                stepButton("minus", delta: -step)
                TextField("", text: $text)
                    .keyboardType(.numberPad)
                    .font(Theme.homePrimary)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .frame(minWidth: 32, maxWidth: 60, minHeight: 44)
                    .onChange(of: text) { _, new in
                        let digits = new.filter(\.isNumber)
                        if digits != new { text = String(digits) }
                        if let value = Int(digits), (lower...upper).contains(value) {
                            onChange(value)
                        }
                    }
                    .onSubmit(onCommit)
                stepButton("plus", delta: step)
            }
        }
    }

    private func stepButton(_ symbol: String, delta: Int) -> some View {
        Button {
            let current = Int(text) ?? lower
            let next = min(upper, max(lower, current + delta))
            text = "\(next)"
            onChange(next)
        } label: {
            Image(systemName: symbol)
                .font(Theme.homeSecondary.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(delta > 0 ? "Increase \(title)" : "Decrease \(title)")
    }
}
