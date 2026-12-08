import Combine
import Foundation

/// One saved reading position. `page` is the canonical mushaf page shown
/// when the bookmark was made; `chapter` is the stable identifier used for
/// navigation, so a bookmark can never point at the wrong surah.
public struct Bookmark: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let chapter: Int
    public let page: Int
    public let created: Date

    public init(
        id: UUID = UUID(), chapter: Int, page: Int, created: Date = Date()
    ) {
        self.id = id
        self.chapter = chapter
        self.page = page
        self.created = created
    }
}

/// The single store behind the Mushaf bookmark button and bookmark list.
/// Bookmarks are user data, kept beside the rest of the app's preferences
/// in `UserDefaults`; no Quranic text or recitation metadata lives here.
@MainActor
public final class BookmarkStore: ObservableObject {
    public static let shared = BookmarkStore()

    @Published public private(set) var items: [Bookmark] = []

    private let defaults: UserDefaults
    private let storageKey = "quran.bookmarks.v1"
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? decoder.decode([Bookmark].self, from: data) {
            items = decoded
        }
    }

    public func isBookmarked(_ chapter: Int) -> Bool {
        items.contains { $0.chapter == chapter }
    }

    public func toggle(chapter: Int, page: Int) {
        if let existing = items.first(where: { $0.chapter == chapter }) {
            remove(existing)
        } else {
            items.insert(
                Bookmark(chapter: chapter, page: page), at: 0
            )
            save()
        }
    }

    public func remove(_ bookmark: Bookmark) {
        items.removeAll { $0.id == bookmark.id }
        save()
    }

    private func save() {
        guard let data = try? encoder.encode(items) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
