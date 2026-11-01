import QuranCore
import SwiftUI

/// Mushaf: the reading tab. It is an index and a resume point, not a second
/// player — playback stays on the bar, reading is its own activity.
///
/// The list is the whole 114 rather than a "recent" subset: a mushaf whose
/// index hides surahs is a table of contents, not a mushaf.
struct MushafView: View {
    @ObservedObject var env: AppEnvironment
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingSection) {
                continueCard
                surahList
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSm)
            .padding(.bottom, Theme.spacingSection)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle("Mushaf")
        .searchable(text: $query, prompt: "Search surahs")
    }

    // MARK: - Continue

    /// The card always leads somewhere: after the first open it resumes the
    /// exact ayah, before that it opens Al-Fatihah. Both are the same
    /// `NavigationLink`, so there is no dead state on a fresh install.
    private var continueCard: some View {
        let chapterID = env.settings.mushafChapter
        let surah = env.loader.surah(chapterID)
        let ayah = max(1, env.settings.mushafAyah)
        let didOpen = env.settings.hasOpenedMushaf

        return NavigationLink(value: Route.mushaf(chapterID)) {
            GlassCard {
                HStack(spacing: Theme.spacingMd) {
                    VStack(alignment: .leading, spacing: Theme.spacingXs) {
                        Text(didOpen ? "Continue reading" : "Start reading")
                            .font(Theme.cardSubtitle)
                            .foregroundStyle(Theme.textSecondary)
                        Text(surah?.nameSimple ?? "Al-Fatihah")
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text(didOpen ? "Ayah \(ayah) · \(surah?.versesCount ?? 0) verses"
                                     : "The whole mushaf, in Uthmani script")
                            .font(Theme.surahMeta)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: Theme.spacingSm)
                    Text(surah?.nameArabic ?? "")
                        .font(Theme.mushafListArabic)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the mushaf")
    }

    // MARK: - Surahs

    private var surahList: some View {
        VStack(alignment: .leading, spacing: Theme.spacingMd) {
            SectionLabel(text: "Surahs")
            if visibleChapters.isEmpty {
                SearchEmptyState(query: query, noun: "surah")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(visibleChapters, id: \.id) { surah in
                        row(surah)
                        if surah.id != visibleChapters.last?.id {
                            Rectangle().fill(Theme.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private var visibleChapters: [Surah] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return env.loader.chapters }
        return env.loader.chapters.filter {
            $0.nameSimple.lowercased().contains(needle)
                || $0.translatedName.lowercased().contains(needle)
                || $0.nameArabic.contains(needle)
        }
    }

    private func row(_ surah: Surah) -> some View {
        NavigationLink(value: Route.mushaf(surah.id)) {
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
                    Text("\(surah.versesCount) verses · \(surah.revelationPlace.capitalized)")
                        .font(Theme.surahMeta)
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer(minLength: Theme.spacingSm)

                Text(surah.nameArabic)
                    .font(Theme.mushafListArabic)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.vertical, Theme.spacingSm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(surah.nameSimple), \(surah.versesCount) verses, \(surah.revelationPlace)"
        )
    }
}
