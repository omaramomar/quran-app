import QuranCore
import SwiftUI

/// What each colour on the mushaf means.
///
/// Eight rows is the whole key: the four madd lengths that account for most of
/// a page, then ghunnah, qalqalah, tafkhim and silence. Idgham, ikhfa and
/// iqlab have no row because they have no ink — see `TajweedRule.group`.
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
        case .maddNecessary: return "Madd 6 · necessary"
        case .maddObligatory: return "Madd 4–5 · obligatory"
        case .maddPermissible: return "Madd 2–6 · permissible"
        case .maddNormal: return "Madd 2 · normal"
        case .ghunnah: return "Ghunnah · nasalisation"
        case .qalqalah: return "Qalqalah · echo"
        case .tafkhim: return "Tafkhim · emphasis"
        case .silent: return "Silent"
        }
    }

    private func detail(_ group: TajweedGroup) -> String {
        switch group {
        case .maddNecessary:
            return "Hold the vowel for six beats — the longest prolongation."
        case .maddObligatory:
            return "Hold it for four or five beats."
        case .maddPermissible:
            return "May be held for two to six beats, depending on the reading."
        case .maddNormal:
            return "The natural vowel: hold it for two beats."
        case .ghunnah:
            return "Let the sound resonate through the nose."
        case .qalqalah:
            return "A slight bounce on a letter that carries no vowel."
        case .tafkhim:
            return "Recite the seven heavy letters full-mouthed — خ ص ض غ ط ق ظ"
        case .silent:
            return "Not pronounced: hamzat al-wasl, the assimilated laam, and silent letters."
        }
    }
}
