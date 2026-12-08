import QuranCore
import SwiftUI

/// Search by surah name (English or Arabic) or by its canonical number in
/// the mushaf. Selection is an ID, so it cannot resolve to a different surah
/// even if the list order changes.
struct SurahSearchSheet: View {
    let chapters: [Surah]
    let select: (Int) -> Void

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var results: [Surah] {
        chapters.filter { SurahSearch.matches($0, query: query) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(results, id: \.id) { surah in
                    Button {
                        select(surah.id)
                        dismiss()
                    } label: {
                        HStack(spacing: Theme.spacingMd) {
                            Text("\(surah.id)")
                                .font(Theme.surahMeta)
                                .monospacedDigit()
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 28, alignment: .leading)

                            VStack(alignment: .leading, spacing: Theme.spacingXs) {
                                Text(surah.nameSimple)
                                    .font(Theme.surahName)
                                    .foregroundStyle(Theme.textPrimary)
                                Text(surah.nameArabic)
                                    .font(Theme.mushafHeadingFont(for: 360))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.bgPrimary)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Go to surah")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationBackground(Theme.bgPrimary)
    }
}
