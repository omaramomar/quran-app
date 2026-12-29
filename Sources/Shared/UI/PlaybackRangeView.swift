import QuranCore
import SwiftUI

/// Home's "Playback Settings": scroll-wheel pickers for the starting verse,
/// ending verse and repetition count, plus a short reciter menu.
///
/// The values live on `AppEnvironment`; there is no separate Play range row.
/// Picker sheets apply their selection live and start the configured range as
/// soon as the sheet is dismissed, and picking a reciter starts it at once.
/// The engine walks across surahs and stops after the requested number of full
/// passes through the range.
struct PlaybackRangeView: View {
    @ObservedObject var env: AppEnvironment

    @State private var sheet: Sheet?
    /// The settings as they were when the active sheet opened, so dismissal
    /// can tell a real selection from a sheet the user opened and closed.
    @State private var rangeBeforeSheet: AppEnvironment.RangeSettings?

    private enum Sheet: Int, Identifiable {
        case start, end, repetitions
        var id: Int { rawValue }
    }

    private var config: AppEnvironment.RangeSettings { env.rangeSettings }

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
                value: "\(surahName(config.startChapter)) - \(config.startChapter):\(config.startAyah)"
            ) { openSheet(.start) }
            field(
                label: "Ending Verse",
                value: "\(surahName(config.endChapter)) - \(config.endChapter):\(config.endAyah)"
            ) { openSheet(.end) }
            field(
                label: "Repetitions",
                value: "\(config.repetitions) \(config.repetitions == 1 ? "time" : "times")"
            ) { openSheet(.repetitions) }

            Text("Reciter")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.spacingSm)

            reciterMenu
        }
        .sheet(item: $sheet, onDismiss: sheetDismissed) { active in
            sheetContent(active)
                .background(Theme.bgPrimary.ignoresSafeArea())
                .presentationBackground(Theme.bgPrimary)
                .presentationDetents([.height(320)])
                .presentationDragIndicator(.visible)
        }
    }

    private func openSheet(_ next: Sheet) {
        rangeBeforeSheet = env.rangeSettings
        sheet = next
    }

    /// A picker sheet is the selection gesture: closing it after changing the
    /// range starts that range immediately, with no separate play press.
    private func sheetDismissed() {
        defer { rangeBeforeSheet = nil }
        guard let before = rangeBeforeSheet, before != env.rangeSettings else { return }
        env.playArmedRange()
    }

    private func surahName(_ chapter: Int) -> String {
        env.loader.surah(chapter)?.nameSimple ?? ""
    }

    @ViewBuilder
    private func sheetContent(_ active: Sheet) -> some View {
        switch active {
        case .repetitions:
            VStack(spacing: Theme.spacingMd) {
                sheetTitle("Repetitions")
                Picker("Repetitions", selection: repetitionsBinding) {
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
                chapter: config.startChapter,
                chapterBinding: startChapterBinding,
                ayahBinding: startAyahBinding
            )
        case .end:
            verseSheet(
                title: "Ending Verse",
                chapter: config.endChapter,
                chapterBinding: endChapterBinding,
                ayahBinding: endAyahBinding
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
        chapter: Int,
        chapterBinding: Binding<Int>,
        ayahBinding: Binding<Int>
    ) -> some View {
        let ayahCount = env.loader.surah(chapter)?.versesCount ?? 1
        return VStack(spacing: Theme.spacingSm) {
            sheetTitle(title)
            Text(surahName(chapter))
                .font(Theme.homeSecondary)
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: Theme.spacingMd) {
                Picker("Surah", selection: chapterBinding) {
                    ForEach(env.loader.chapters, id: \.id) { surah in
                        Text("\(surah.id) · \(surah.nameSimple)").tag(surah.id)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)

                Picker("Ayah", selection: ayahBinding) {
                    ForEach(1...max(1, ayahCount), id: \.self) { number in
                        Text("\(number)").tag(number)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var reciterMenu: some View {
        Menu {
            ForEach(playableReciters, id: \.id) { option in
                Button {
                    selectReciter(option.id)
                } label: {
                    if option.id == config.reciterID {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                }
            }
        } label: {
            fieldLabel(
                title: "Reciter",
                value: env.loader.reciter(config.reciterID)?.displayName ?? ""
            )
        }
        .buttonStyle(.plain)
    }

    /// Picking a reciter finishes the selection just like closing a picker
    /// sheet, so the configured range starts with that reciter right away.
    private func selectReciter(_ id: Int) {
        let before = env.rangeSettings
        env.updateRange { $0.reciterID = id }
        guard env.rangeSettings != before else { return }
        env.playArmedRange()
    }

    /// Only reciters with bundled timing maps can honour an exact ayah range.
    private var playableReciters: [Reciter] {
        env.loader.reciters.filter {
            env.loader.timings(reciter: $0.id, chapter: 1) != nil
        }
    }

    // MARK: - Bindings into the environment's range settings

    private var startChapterBinding: Binding<Int> {
        Binding(get: { config.startChapter }, set: { setStart(chapter: $0) })
    }

    private var startAyahBinding: Binding<Int> {
        Binding(get: { config.startAyah }, set: { setStart(ayah: $0) })
    }

    private var endChapterBinding: Binding<Int> {
        Binding(get: { config.endChapter }, set: { setEnd(chapter: $0) })
    }

    private var endAyahBinding: Binding<Int> {
        Binding(get: { config.endAyah }, set: { setEnd(ayah: $0) })
    }

    private var repetitionsBinding: Binding<Int> {
        Binding(
            get: { config.repetitions },
            set: { value in env.updateRange { $0.repetitions = value } }
        )
    }

    private func setStart(chapter: Int? = nil, ayah: Int? = nil) {
        var next = config
        if let chapter {
            next.startChapter = min(max(1, chapter), env.loader.chapters.count)
            let count = env.loader.surah(next.startChapter)?.versesCount ?? 1
            next.startAyah = min(max(1, next.startAyah), count)
        }
        if let ayah {
            let count = env.loader.surah(next.startChapter)?.versesCount ?? 1
            next.startAyah = min(max(1, ayah), count)
        }
        if next.startChapter > next.endChapter
            || (next.startChapter == next.endChapter && next.startAyah > next.endAyah) {
            next.endChapter = next.startChapter
            next.endAyah = next.startAyah
        }
        env.updateRange { $0 = next }
    }

    private func setEnd(chapter: Int? = nil, ayah: Int? = nil) {
        var next = config
        if let chapter {
            next.endChapter = min(max(1, chapter), env.loader.chapters.count)
            let count = env.loader.surah(next.endChapter)?.versesCount ?? 1
            next.endAyah = min(max(1, next.endAyah), count)
        }
        if let ayah {
            let count = env.loader.surah(next.endChapter)?.versesCount ?? 1
            next.endAyah = min(max(1, ayah), count)
        }
        if next.endChapter < next.startChapter
            || (next.endChapter == next.startChapter && next.endAyah < next.startAyah) {
            next.startChapter = next.endChapter
            next.startAyah = next.endAyah
        }
        env.updateRange { $0 = next }
    }

    // MARK: - Field chrome

    private func field(
        label: String,
        value: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            fieldLabel(title: label, value: value)
        }
        .buttonStyle(.plain)
    }

    private func fieldLabel(title: String, value: String) -> some View {
        HStack(spacing: Theme.spacingSm) {
            Text(title)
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
}
