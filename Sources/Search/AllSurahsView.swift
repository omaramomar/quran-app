import QuranCore
import SwiftUI

/// All Surahs (spec §4): the 114 rows with the `Listed / Not Yet` split that
/// shows what the current reciter's khatma has actually covered.
///
/// "Listed" is asked of `HistoryRecorder` with the *active* reciter's
/// millisecond map: the threshold compares listened seconds against that
/// reciter's own timings, and the recorder does the unit conversion so no
/// call site can pass seconds where milliseconds were meant.
struct AllSurahsView: View {
    @ObservedObject var env: AppEnvironment

    private enum Scope: String, CaseIterable, Identifiable {
        case listed, notYet
        var id: String { rawValue }
    }

    /// `.notYet` rather than `.listed`: the segment order is the spec's, but
    /// the *default* has to be the one that is useful before anything has been
    /// listened to. Opening All Surahs on a fresh install to "Listed 0" and an
    /// empty list would present the screen's primary job — all 114 rows — as
    /// a failure state.
    @State private var scope: Scope = .notYet
    @State private var query = ""

    var body: some View {
        // Asked once for the whole screen: the segment counts, the emptiness
        // check and the list membership all need it, and each additional ask
        // would be another pass over the log.
        let listed = listedIDs
        let visible = visibleChapters(listed: listed)

        ScrollView {
            VStack(spacing: Theme.spacingMd) {
                segmented(listed: listed)
                if visible.isEmpty {
                    emptyState
                        .padding(.top, Theme.spacingSection)
                } else {
                    list(visible: visible)
                }
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSm)
            .frame(maxWidth: .infinity)
        }
        .hideChromeOnScroll(env: env)
        .screenBackground()
        .navigationTitle("All Surahs")
        .searchable(text: $query, prompt: "Search surahs")
    }

    // MARK: - Data

    private var chapters: [Surah] { env.loader.chapters }

    /// One map, shared by the Listed test and the trailing duration column,
    /// so the two can never disagree about the same surah.
    private var durations: [Int: Int] {
        env.loader.durationsMsByChapter(reciter: env.settings.reciterID)
    }

    private var listedIDs: Set<Int> {
        env.history.listedChapters(durationsMs: durations)
    }

    private func visibleChapters(listed: Set<Int>) -> [Surah] {
        let scoped = chapters.filter { scope == .listed ? listed.contains($0.id) : !listed.contains($0.id) }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return scoped }
        return scoped.filter {
            $0.nameSimple.lowercased().contains(needle)
                || $0.translatedName.lowercased().contains(needle)
        }
    }

    // MARK: - Filter

    private func segmented(listed: Set<Int>) -> some View {
        Picker("Progress", selection: $scope) {
            Text("Listed \(listed.count)").tag(Scope.listed)
            Text("Not Yet \(chapters.count - listed.count)").tag(Scope.notYet)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Progress filter")
    }

    // MARK: - List

    private func list(visible: [Surah]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(visible, id: \.id) { surah in
                row(surah)
                if surah.id != visible.last?.id {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                }
            }
        }
        .padding(.bottom, Theme.spacingSection)
    }

    private func row(_ surah: Surah) -> some View {
        Button {
            // The threshold was measured against *this* reciter's lengths, so
            // playback uses that same reciter — playing someone else would let
            // a row you just counted as Listed stop being Listed.
            env.play(chapter: surah.id)
        } label: {
            HStack(spacing: Theme.spacingMd) {
                Text("\(surah.id)")
                    .font(Theme.timestamp)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 24, alignment: .leading)

                VStack(alignment: .leading, spacing: Theme.spacingXs) {
                    Text(surah.nameSimple)
                        .font(Theme.surahName)
                        .foregroundStyle(Theme.textPrimary)
                    Text("\(surah.versesCount) verses")
                        .font(Theme.surahMeta)
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer(minLength: Theme.spacingSm)

                // A reciter without timings for this surah has no duration
                // to report; blank is honest where "0:00" would be a lie.
                if let ms = durations[surah.id] {
                    Text(TimeFormat.clock(ms: ms))
                        .font(Theme.surahMeta)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, Theme.spacingXs)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(surah.nameSimple), \(surah.versesCount) verses")
    }

    // MARK: - Empty

    /// The threshold is read from `History` rather than written into copy,
    /// so the help text cannot drift away from the rule that decides it.
    private var listedThresholdPercent: Int {
        Int((History.listedThreshold * 100).rounded())
    }

    private var emptyState: some View {
        Group {
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SearchEmptyState(query: query, noun: "surah")
            } else if scope == .listed {
                EmptyStateView(
                    systemImage: "circle.dotted",
                    title: "Nothing listed yet",
                    message: "A surah is listed once you have heard \(listedThresholdPercent)% of it."
                )
            } else {
                EmptyStateView(
                    systemImage: "checkmark.circle",
                    title: "Everything is listed",
                    message: "You have passed the \(listedThresholdPercent)% mark on every surah."
                )
            }
        }
    }
}
