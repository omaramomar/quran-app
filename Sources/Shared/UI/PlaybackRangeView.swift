import QuranCore
import SwiftUI

/// Home's "Playback Settings": scroll-wheel pickers for the starting verse,
/// ending verse and repetition count, a short reciter menu, and Play range.
/// Picker sheets apply their selection live — there is no Done button; swipe
/// the sheet away when finished. The engine walks across surahs and stops after
/// the requested number of full passes through the range.
struct PlaybackRangeView: View {
    @ObservedObject var env: AppEnvironment

    @State private var startChapter: Int
    @State private var startAyah: Int
    @State private var endChapter: Int
    @State private var endAyah: Int
    @State private var reciterID: Int
    @State private var repetitions = 1

    @State private var sheet: Sheet?

    private enum Sheet: Int, Identifiable {
        case start, end, repetitions
        var id: Int { rawValue }
    }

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

            field(
                label: "Starting Verse",
                value: "\(env.loader.surah(startChapter)?.nameSimple ?? "") - \(startChapter):\(startAyah)"
            ) { sheet = .start }
            field(
                label: "Ending Verse",
                value: "\(env.loader.surah(endChapter)?.nameSimple ?? "") - \(endChapter):\(endAyah)"
            ) { sheet = .end }
            field(
                label: "Repetitions",
                value: "\(repetitions) \(repetitions == 1 ? "time" : "times")"
            ) { sheet = .repetitions }

            Text("Reciter")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.spacingSm)

            reciterMenu
            playRangeRow
        }
        .sheet(item: $sheet) { active in
            sheetContent(active)
                .background(Theme.bgPrimary.ignoresSafeArea())
                .presentationBackground(Theme.bgPrimary)
                .presentationDetents([.height(320)])
                .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder
    private func sheetContent(_ active: Sheet) -> some View {
        switch active {
        case .repetitions:
            VStack(spacing: Theme.spacingMd) {
                sheetTitle("Repetitions")
                Picker("Repetitions", selection: $repetitions) {
                    ForEach(1...30, id: \.self) { count in
                        Text("\(count) \(count == 1 ? "time" : "times")").tag(count)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .padding(.horizontal, Theme.spacingScreen)
                Spacer(minLength: 0)
            }
        case .start:
            verseSheet(
                title: "Starting Verse",
                chapter: $startChapter,
                ayah: $startAyah,
                ayahCount: env.loader.surah(startChapter)?.versesCount ?? 1,
                isStart: true
            )
        case .end:
            verseSheet(
                title: "Ending Verse",
                chapter: $endChapter,
                ayah: $endAyah,
                ayahCount: env.loader.surah(endChapter)?.versesCount ?? 1,
                isStart: false
            )
        }
    }

    private func sheetTitle(_ text: String) -> some View {
        Text(text)
            .font(Theme.homePrimary)
            .foregroundStyle(Theme.textPrimary)
            .padding(.top, Theme.spacingMd)
    }

    private func verseSheet(
        title: String,
        chapter: Binding<Int>,
        ayah: Binding<Int>,
        ayahCount: Int,
        isStart: Bool
    ) -> some View {
        VStack(spacing: Theme.spacingSm) {
            sheetTitle(title)
            Text(env.loader.surah(chapter.wrappedValue)?.nameSimple ?? "")
                .font(Theme.homeSecondary)
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: Theme.spacingMd) {
                Picker("Surah", selection: chapter) {
                    ForEach(env.loader.chapters, id: \.id) { surah in
                        Text("\(surah.id) · \(surah.nameSimple)").tag(surah.id)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)

                Picker("Ayah", selection: ayah) {
                    ForEach(1...max(1, ayahCount), id: \.self) { number in
                        Text("\(number)").tag(number)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: chapter.wrappedValue) { _, newChapter in
            let count = env.loader.surah(newChapter)?.versesCount ?? 1
            if isStart {
                startAyah = min(startAyah, count)
                enforceOrder(changedStart: true)
            } else {
                endAyah = min(endAyah, count)
                enforceOrder(changedStart: false)
            }
        }
        .onChange(of: ayah.wrappedValue) { _, _ in
            enforceOrder(changedStart: isStart)
        }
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
            field(label: "Reciter", value: env.loader.reciter(reciterID)?.displayName ?? "")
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
                reciter: reciterID,
                repetitions: repetitions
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
            "Play \(startChapter):\(startAyah) to \(endChapter):\(endAyah), "
            + "\(repetitions) \(repetitions == 1 ? "time" : "times")"
        )
    }

    private func field(
        label: String,
        value: String,
        action: @escaping () -> Void = {}
    ) -> some View {
        Button(action: action) {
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
        .buttonStyle(.plain)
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
