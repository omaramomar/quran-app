import QuranCore
import SwiftUI

/// Home's "Playback Settings": choose a starting verse, an ending verse and a
/// reciter, then play exactly that stretch of the Quran. The engine stops at
/// the ending verse and walks across surahs when the range spans more than one.
struct PlaybackRangeView: View {
    @ObservedObject var env: AppEnvironment

    @State private var startChapter: Int
    @State private var startAyah: Int
    @State private var endChapter: Int
    @State private var endAyah: Int
    @State private var reciterID: Int

    init(env: AppEnvironment) {
        self.env = env
        let chapter = env.settings.resumeChapter
        let ayahCount = env.loader.surah(chapter)?.versesCount ?? 1
        _startChapter = State(initialValue: chapter)
        _startAyah = State(initialValue: 1)
        _endChapter = State(initialValue: chapter)
        _endAyah = State(initialValue: ayahCount)
        _reciterID = State(initialValue: env.loader.reciter(97) != nil ? 97 : env.settings.reciterID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.homeItemGap) {
            Text("Playback Settings")
                .font(Theme.nowPlayingTitle)
                .foregroundStyle(Theme.textPrimary)

            Text("Select Range")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)

            verseMenu(isStart: true)
            verseMenu(isStart: false)

            Text("Reciter")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.spacingSm)

            reciterMenu
            playRangeRow
        }
    }

    private func verseMenu(isStart: Bool) -> some View {
        let chapter = isStart ? startChapter : endChapter
        let ayah = isStart ? startAyah : endAyah
        let surah = env.loader.surah(chapter)
        let label = isStart ? "Starting Verse" : "Ending Verse"
        return Menu {
            Section("Surah") {
                ForEach(env.loader.chapters, id: \.id) { option in
                    if chapter == option.id {
                        Label("\(option.nameSimple) - \(option.id)", systemImage: "checkmark")
                    } else {
                        Text("\(option.nameSimple) - \(option.id)")
                    }
                }
            }
            Section("Ayah") {
                ForEach(1...(surah?.versesCount ?? 1), id: \.self) { option in
                    if ayah == option {
                        Label("\(option)", systemImage: "checkmark")
                    } else {
                        Text("\(option)")
                    }
                }
            }
        } label: {
            rangeField(
                label: label,
                value: "\(surah?.nameSimple ?? "") - \(chapter):\(ayah)"
            )
        }
        .buttonStyle(.plain)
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
            rangeField(
                label: "Reciter",
                value: env.loader.reciter(reciterID)?.displayName ?? ""
            )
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

    private func rangeField(label: String, value: String) -> some View {
        HStack(spacing: Theme.spacingSm) {
            Text(label)
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: Theme.spacingSm)
            Text(value)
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

    private func selectChapter(_ chapter: Int, isStart: Bool) {
        let ayahCount = env.loader.surah(chapter)?.versesCount ?? 1
        if isStart {
            startChapter = chapter
            startAyah = min(startAyah, ayahCount)
            enforceOrder(changedStart: true)
        } else {
            endChapter = chapter
            endAyah = min(endAyah, ayahCount)
            enforceOrder(changedStart: false)
        }
    }

    private func selectAyah(_ ayah: Int, isStart: Bool) {
        if isStart {
            startAyah = ayah
            enforceOrder(changedStart: true)
        } else {
            endAyah = ayah
            enforceOrder(changedStart: false)
        }
    }

    /// Keep the range ordered without disabling either picker: moving one end
    /// past the other carries the opposite end along with it.
    private func enforceOrder(changedStart: Bool) {
        let startBeforeEnd = startChapter < endChapter
            || (startChapter == endChapter && startAyah <= endAyah)
        guard !startBeforeEnd else { return }
        if changedStart {
            endChapter = startChapter
            endAyah = startAyah
        } else {
            startChapter = endChapter
            startAyah = endAyah
        }
    }
}
