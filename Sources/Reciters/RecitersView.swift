import QuranCore
import SwiftUI

/// Reciters (spec §4): a grid of circular avatars behind the three filters
/// the reference ships with — `All / Favorites {n} / Downloaded {n}`.
///
/// The counts in the segment titles are live: Favorites is what the user has
/// hearted, Downloaded is what is actually on the device — so the control
/// doubles as a status read-out instead of a label that can drift.
///
/// The heart that fills Favorites lives on the reciter detail screen, so the
/// empty Favorites segment points at it rather than growing a second heart
/// on a screen the spec does not give one to.
struct RecitersView: View {
    @ObservedObject var env: AppEnvironment

    private enum Filter: String, CaseIterable, Identifiable {
        case all, favorites, downloaded
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var query = ""

    /// Three fixed columns rather than an adaptive count: the reference grid
    /// is three avatars wide, and a fixed count keeps the circles from
    /// collapsing to icon size on the widest supported device.
    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: Theme.spacingMd),
        count: 3
    )

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spacingMd) {
                podcastEntry
                segmented
                if visibleReciters.isEmpty {
                    emptyState
                        .padding(.top, Theme.spacingSection)
                } else {
                    grid
                }
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSm)
            .frame(maxWidth: .infinity)
        }
        .hideChromeOnScroll(env: env)
        .screenBackground()
        .navigationTitle("Reciters")
        // The spec's tab bar asks for a magnifier; this is the only screen
        // with a reciter list to search, so this is where it attaches.
        .searchable(text: $query, prompt: "Search reciters")
        .toolbar {
            // All Surahs is a declared `Route` with nothing else to push it;
            // the list icon lives here because this tab is where browsing
            // the catalogue starts.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    downloadEverything()
                } label: {
                    Image(systemName: "arrow.down.to.line")
                        .imageScale(.large)
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("Download all reciters and Al Shaarawy")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.allSurahs) {
                    Image(systemName: "list.number")
                        .imageScale(.large)
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("All surahs")
            }
        }
    }

    private var podcastEntry: some View {
        NavigationLink(value: Route.podcasts) {
            GlassCard {
                HStack(spacing: Theme.spacingMd) {
                    Image(systemName: "podcast")
                        .font(.system(size: Theme.cardIconSize, weight: .bold))
                        .foregroundStyle(Theme.podcastPurple)
                        .frame(width: 26, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Al Shaarawy")
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text("Podcast · \(env.loader.podcastEpisodes.count) episodes")
                            .font(Theme.cardSubtitle)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func downloadEverything() {
        for reciter in env.loader.reciters {
            env.downloads.enqueueAll(reciter: reciter.id)
        }
        for episode in env.loader.podcastEpisodes {
            env.downloads.enqueue(reciter: 200, chapter: episode.id)
        }
    }

    // MARK: - Filter

    private var segmented: some View {
        Picker("Filter", selection: $filter) {
            Text("All").tag(Filter.all)
            Text("Favorites \(favoriteCount)").tag(Filter.favorites)
            Text("Downloaded \(downloadedReciterCount)").tag(Filter.downloaded)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Filter")
    }

    private var favoriteCount: Int {
        env.settings.favoriteReciterIDs.count
    }

    /// A reciter counts as downloaded once at least one of their surahs is
    /// on the device — the segment promises "Downloaded", so it must not
    /// count queued or failed attempts.
    private var downloadedReciterCount: Int {
        env.loader.reciters.filter {
            !env.downloads.downloadedChapters(reciter: $0.id).isEmpty
        }.count
    }

    // MARK: - Data

    private var visibleReciters: [Reciter] {
        let base: [Reciter]
        switch filter {
        case .all:
            base = env.loader.reciters
        case .favorites:
            let hearts = Set(env.settings.favoriteReciterIDs)
            base = env.loader.reciters.filter { hearts.contains($0.id) }
        case .downloaded:
            base = env.loader.reciters.filter {
                !env.downloads.downloadedChapters(reciter: $0.id).isEmpty
            }
        }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return base }
        // `displayName` is name plus style, so searching a bare name and
        // searching "name style" both hit without a second predicate.
        return base.filter {
            $0.displayName.lowercased().contains(needle)
                || ($0.arabicName?.contains(needle) ?? false)
        }
    }

    // MARK: - Grid

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: Theme.spacingMd) {
            ForEach(visibleReciters, id: \.id) { reciter in
                NavigationLink(value: Route.reciterDetail(reciter.id)) {
                    cell(reciter)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, Theme.spacingSection)
    }

    private func cell(_ reciter: Reciter) -> some View {
        VStack(spacing: Theme.spacingSm) {
            HeroImage(reciterID: reciter.id)
                // Sized by the column, not by a constant, so the avatar is
                // a true circle at every grid width.
                .aspectRatio(1, contentMode: .fit)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))

            Text(reciter.displayName)
                .font(Theme.cardTitle)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity)

            Text(cellMeta(reciter))
                .font(Theme.timestamp)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.spacingSm)
        .contentShape(Rectangle())
        .accessibilityHint("Opens this reciter's surahs")
    }

    /// The small line under the name: how much of this reciter is on the
    /// device, or — when nothing is — the length of the full recitation,
    /// which is the other number worth comparing across reciters.
    private func cellMeta(_ reciter: Reciter) -> String {
        let downloaded = env.downloads.downloadedChapters(reciter: reciter.id).count
        guard downloaded > 0 else {
            return TimeFormat.clock(ms: env.loader.totalDurationMs(reciter: reciter.id))
        }
        return "\(downloaded) downloaded"
    }

    // MARK: - Empty

    private var emptyState: some View {
        Group {
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SearchEmptyState(query: query, noun: "reciter")
            } else if filter == .favorites {
                EmptyStateView(
                    systemImage: "heart",
                    title: "No favorites yet",
                    message: "Tap the heart on a reciter's page to keep them here."
                )
            } else if filter == .downloaded {
                EmptyStateView(
                    systemImage: "arrow.down.circle",
                    title: "Nothing downloaded",
                    message: "Surahs you download from a reciter's page appear here."
                )
            } else {
                EmptyStateView(
                    systemImage: "person.2",
                    title: "No reciters",
                    message: "This build has no recitation sources bundled."
                )
            }
        }
    }
}
