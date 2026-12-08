import QuranCore
import SwiftUI

/// Saved Mushaf positions. Tapping one opens that surah; the page number is
/// shown so the bookmark is recognisable when several surahs were saved.
struct BookmarkSheet: View {
    let chapters: [Surah]
    let select: (Int) -> Void

    @ObservedObject private var store = BookmarkStore.shared
    @Environment(\.dismiss) private var dismiss

    private func name(_ chapter: Int) -> String {
        chapters.first { $0.id == chapter }?.nameSimple ?? "Surah \(chapter)"
    }

    var body: some View {
        NavigationStack {
            List {
                if store.items.isEmpty {
                    EmptyStateView(
                        systemImage: "bookmark",
                        title: "No bookmarks yet",
                        message: "Bookmark a page from the Mushaf's ⋯ menu to return to it later."
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(store.items) { bookmark in
                        HStack(spacing: Theme.spacingMd) {
                            Button {
                                select(bookmark.chapter)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: Theme.spacingXs) {
                                    Text(name(bookmark.chapter))
                                        .font(Theme.surahName)
                                        .foregroundStyle(Theme.textPrimary)
                                    Text("Page \(bookmark.page)")
                                        .font(Theme.surahMeta)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer(minLength: Theme.spacingSm)

                            Button {
                                store.remove(bookmark)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove bookmark")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.bgPrimary)
            .navigationTitle("Bookmarks")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationBackground(Theme.bgPrimary)
    }
}
