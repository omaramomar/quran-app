import QuranCore
import SwiftUI

/// What each colour on the mushaf means.
///
/// Seven rows is the whole key: the seventeen upstream rule classes collapse
/// into seven teaching colours (`TajweedGroup`), because the point of a
/// colour key is to be remembered, not to enumerate every sub-rule.
struct TajweedLegendView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacingSection) {
                    Text("Colours mark how a letter is recited. The text is the same Quran either way.")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 0) {
                        ForEach(TajweedGroup.allCases, id: \.self) { group in
                            row(group)
                            if group != TajweedGroup.allCases.last {
                                Rectangle().fill(Theme.hairline).frame(height: 1)
                            }
                        }
                    }

                    Text("Tajweed edition: Quran.com Uthmani-tajweed text, CC BY 4.0.")
                        .font(Theme.timestamp)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, Theme.spacingScreen)
                .padding(.top, Theme.spacingSm)
                .padding(.bottom, Theme.spacingSection)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .screenBackground()
            .navigationTitle("Tajweed key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func row(_ group: TajweedGroup) -> some View {
        HStack(alignment: .top, spacing: Theme.spacingMd) {
            Circle()
                .fill(Theme.tajweed(group))
                .frame(width: Theme.tajweedDot, height: Theme.tajweedDot)
                .padding(.top, 5)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacingXs) {
                Text(title(group))
                    .font(Theme.cardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(detail(group))
                    .font(Theme.cardSubtitle)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.spacingMd)
        .accessibilityElement(children: .combine)
    }

    private func title(_ group: TajweedGroup) -> String {
        switch group {
        case .madd: return "Madd · elongation"
        case .ghunnah: return "Ghunnah · nasalisation"
        case .idgham: return "Idgham · merging"
        case .ikhfa: return "Ikhfa · concealment"
        case .iqlab: return "Iqlab · conversion"
        case .qalqalah: return "Qalqalah · echo"
        case .silent: return "Silent"
        }
    }

    private func detail(_ group: TajweedGroup) -> String {
        switch group {
        case .madd:
            return "Hold the vowel for its counted beats."
        case .ghunnah:
            return "Let the sound resonate through the nose."
        case .idgham:
            return "One letter flows into the next instead of being sounded alone."
        case .ikhfa:
            return "A light nasal sound, between fully clear and fully merged."
        case .iqlab:
            return "The noon becomes a meem sound before baa."
        case .qalqalah:
            return "A slight bounce on a letter that carries no vowel."
        case .silent:
            return "Not pronounced: hamzat al-wasl and the assimilated laam."
        }
    }
}
