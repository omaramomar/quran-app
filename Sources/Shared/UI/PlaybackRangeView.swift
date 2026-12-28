import QuranCore
import SwiftUI

/// Home's "Playback Settings": scroll-wheel pickers for the starting verse,
/// ending verse and repetition count, a short reciter menu, and Play range.
/// The engine walks across surahs and stops after the requested number of full
/// passes through the range.
struct PlaybackRangeView: View {
    @ObservedObject var env: AppEnvironment

    @State private var startChapter: Int
    @State private var startAyah: Int
    @State private var endChapter: Int
    @State private var endAyah: Int
    @State private var reciterID: Int
    @State private var repetitions = 1

    @State private var sheet: Sheet?
    @State private var draftChapter = 1
    @State private var draftAyah = 1
    @State private var draftRepetitions = 1

    private enum Sheet: Identifiable {
        case start, end, repetitions
        var id: Int {
            switch self {
            case .start: return 1
            case .end: return 2
            case .repetitions: return 3
            }
        }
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
            ) {
                draftChapter = startChapter
                draftAyah = startAyah
                sheet = .start
            }
            field(
                label: "Ending Verse",
                value: "\(env.loader.surah(endChapter)?.nameSimple ?? "") - \(endChapter):\(endAyah)"
            ) {
                draftChapter = endChapter
                draftAyah = endAyah
                sheet = .end
            }
            field(
                label: "Repetitions",
                value: "\(repetitions) \(repetitions == 1 ? "time" : "times")"
            ) {
                draftRepetitions = repetitions
                sheet = .repetitions
            }

            Text("Reciter")
                .font(Theme.homePrimary)
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, Theme.spacingSm)

            reciterMenu
            playRangeRow
        }
        .sheet(item: $sheet) { active in
            NavigationStack {
                sheetContent(active)
                    .background(Theme.bgPrimary.ignoresSafeArea())
                    .navigationTitle(
                        active == .start ? "Starting Verse"
                        : active == .end ? "Ending Verse" : "Repetitions"
                    )
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { commitSheet(active) }
                        }
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { sheet = nil }
                        }
                    }
            }
            .presentationBackground(Theme.bgPrimary)
            .presentationDetents([.height(340)])
        }
    }

    @ViewBuilder
    private func sheetContent(_ active: Sheet) -> some View {
        if active == .repetitions {
            Picker("Repetitions", selection: $draftRepetitions) {
                ForEach(1...30, id: \.self) { count in
                    Text("\(count) \(count == 1 ? "time" : "times")").tag(count)
                }
            }
            .pickerStyle(.wheel)
            .padding(.horizontal, Theme.spacingScreen)
        } else {
            VStack(spacing: Theme.spacingMd) {
                HStack(spacing: Theme.spacingMd) {
                    Text("Surah")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                    Text("Ayah")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
                HStack(spacing: Theme.spacingMd) {
                    Picker("Surah", selection: $draftChapter) {
                        ForEach(env.loader.chapters, id: \.id) { surah in
                            Text("\(surah.id) · \(surah.nameSimple)").tag(surah.id)
                        }
                    }
                    .pickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .onChange(of: draftChapter) { _, chapter in
                        let count = env.loader.surah(chapter)?.versesCount ?? 1
                        draftAyah = min(draftAyah, count)
                    }

                    Picker("Ayah", selection: $draftAyah) {
                        let count = env.loader.surah(draftChapter)?.versesCount ?? 1
                        ForEach(1...count, id: \.self) { ayah in
                            Text("\(ayah)").tag(ayah)
                        }
                    }
                    .pickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }
                Text(env.loader.surah(draftChapter)?.nameSimple ?? "")
                    .font(Theme.homeSecondary)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, Theme.spacingScreen)
        }
    }

    private func commitSheet(_ active: Sheet) {
        switch active {
        case .start:
            startChapter = draftChapter
            startAyah = draftAyah
            enforceOrder(changedStart: true)
        case .end:
            endChapter = draftChapter
            endAyah = draftAyah
            enforceOrder(changedStart: false)
        case .repetitions:
            repetitions = draftRepetitions
        }
        sheet = nil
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
