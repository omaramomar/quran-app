import QuranCore
import SwiftUI
import WidgetKit

// MARK: - Principal class

/// Referenced by `NSExtensionPrincipalClass` in `Info.plist`.
///
/// WidgetKit instantiates widgets through the `@main` `WidgetBundle`, never
/// through a principal class, so this type is never asked to do anything. It
/// exists because `installd` rejects any appex that declares neither a
/// principal class nor a storyboard, and Xcode's widget-extension template
/// omits the key — which surfaces only when sideloading, not via the App Store.
@objc(QuranWidgetPrincipal)
final class QuranWidgetPrincipal: NSObject {}

// MARK: - Bundle

@main
struct QuranWidgetBundle: WidgetBundle {
    var body: some Widget {
        LastListenedWidget()
    }
}

// MARK: - Data

/// The two bundled tables a widget needs, read from the **widget's own** bundle.
///
/// `QuranBundleLoader` is not usable here: it is handed `Bundle.main`, which in
/// an extension is the extension, and it needs `ayahs.json` and the timing map
/// to construct itself — 6.7 MB duplicated into a second bundle so a widget can
/// print a surah name. Only the 19 KB of name tables is copied across instead,
/// decoded directly into the `Codable` types QuranCore already defines.
enum WidgetCatalog {
    static let chapters: [Surah] = load("chapters")
    static let reciters: [Reciter] = load("reciters")

    static func chapter(_ id: Int) -> Surah? {
        chapters.first { $0.id == id }
    }

    static func reciter(_ id: Int) -> Reciter? {
        reciters.first { $0.id == id }
    }

    private static func load<T: Decodable>(_ name: String) -> [T] {
        let bundle = Bundle.main
        let url = bundle.url(forResource: name, withExtension: "json")
            ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "QuranData")
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }
}

// MARK: - Timeline

struct LastListenedEntry: TimelineEntry {
    let date: Date
    /// `nil` when nothing has been played yet, which is the widget's idle state.
    let chapter: Surah?
    let reciter: Reciter?
}

struct LastListenedProvider: TimelineProvider {
    func placeholder(in context: Context) -> LastListenedEntry {
        LastListenedEntry(date: .now,
                          chapter: WidgetCatalog.chapters.first,
                          reciter: WidgetCatalog.reciters.first)
    }

    func getSnapshot(in context: Context, completion: @escaping (LastListenedEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LastListenedEntry>) -> Void) {
        // The snapshot only changes when the app plays something, and the app
        // calls `reloadAllTimelines()` when it does. The period is a backstop
        // for the case where that call never arrives — an hour of a slightly
        // stale surah name costs nothing, and a reload every few minutes would
        // be work done for a value that has not moved.
        let timeline = Timeline(entries: [entry()],
                                policy: .after(Date().addingTimeInterval(3600)))
        completion(timeline)
    }

    private func entry() -> LastListenedEntry {
        guard let snapshot = WidgetBridge.read() else {
            return LastListenedEntry(date: .now, chapter: nil, reciter: nil)
        }
        return LastListenedEntry(date: .now,
                                 chapter: WidgetCatalog.chapter(snapshot.chapterID),
                                 reciter: WidgetCatalog.reciter(snapshot.reciterID))
    }
}

// MARK: - View

struct LastListenedView: View {
    let entry: LastListenedEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            inline
        case .accessoryRectangular:
            rectangular
        case .systemMedium:
            medium
                .containerBackground(for: .widget) { Theme.bgPrimary }
        default:
            small
                .containerBackground(for: .widget) { Theme.bgPrimary }
        }
    }

    // MARK: Home screen

    private var small: some View {
        VStack(alignment: .leading, spacing: Theme.spacingXs) {
            title
            Spacer(minLength: Theme.spacingSm)
            if let reciter = entry.reciter {
                Text(reciter.displayName)
                    .font(Theme.surahMeta)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            playAffordance
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
    }

    private var medium: some View {
        HStack(alignment: .bottom, spacing: Theme.spacingScreen) {
            VStack(alignment: .leading, spacing: Theme.spacingXs) {
                title
                if let reciter = entry.reciter {
                    Text(reciter.displayName)
                        .font(Theme.surahMeta)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            playAffordance
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
    }

    /// Arabic first because that is what the surah *is*; the transliteration
    /// sits under it as the label people search by. Idle state says what to do
    /// rather than showing an empty tile with no words in it.
    private var title: some View {
        Group {
            if let chapter = entry.chapter {
                Text(chapter.nameArabic)
                    .font(Theme.nowPlayingTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(chapter.nameSimple)
                    .font(Theme.cardSubtitle)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            } else {
                Text("Quran Player")
                    .font(Theme.nowPlayingTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("Open to start listening")
                    .font(Theme.cardSubtitle)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
        }
    }

    /// Spec §9: "a `Back to play` deep link via `widgetURL`". The label is
    /// here so the tap has a visible target; the whole widget is the link.
    private var playAffordance: some View {
        HStack(spacing: Theme.spacingXs) {
            // Decorative: the row already reads "Back to play", and a second
            // element for the glyph would announce before the action it
            // labels.
            Image(systemName: "play.fill")
                .accessibilityHidden(true)
            Text(entry.chapter == nil ? "Open app" : "Back to play")
        }
        .font(Theme.surahMeta)
        .foregroundStyle(Theme.textPrimary)
        .lineLimit(1)
    }

    // MARK: Lock screen (spec §9, iOS 16+ accessory)

    // Accessory families are the exception to this app's fixed type scale:
    // the system renders them at the user's chosen text size on the lock
    // screen and refuses to lay them out at a fixed point size.
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.chapter?.nameSimple ?? "Quran Player")
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let reciter = entry.reciter {
                Text(reciter.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var inline: some View {
        Text(inlineLabel)
            .font(.caption)
    }

    private var inlineLabel: String {
        guard let chapter = entry.chapter else { return "Quran Player" }
        guard let reciter = entry.reciter else { return chapter.nameSimple }
        return "\(chapter.nameSimple) · \(reciter.displayName)"
    }
}

// MARK: - Widget

struct LastListenedWidget: Widget {
    static let kind = "com.quranplayer.widget.lastListened"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LastListenedProvider()) { entry in
            LastListenedView(entry: entry)
                .widgetURL(URL(string: "quranplayer://play"))
        }
        .configurationDisplayName("Last listened")
        .description("The surah and reciter you were listening to, one tap from playing again.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
