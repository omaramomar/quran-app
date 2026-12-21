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
    @State private var isGrid = false
    @State private var pinnedSheetReciter: Reciter?

    /// Three fixed columns rather than an adaptive count: the reference grid
    /// is three avatars wide, and a fixed count keeps the circles from
    /// collapsing to icon size on the widest supported device.
    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: Theme.spacingMd),
        count: 3
    )

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingMd) {
                libraryHeader
                if visibleReciters.isEmpty {
                    emptyState
                        .padding(.top, Theme.spacingSection)
                } else if isGrid {
                    grid
                } else {
                    list
                }
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSm)
            .padding(.bottom, Theme.spacingSection)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .hideChromeOnScroll(env: env)
        .screenBackground()
        .navigationTitle("Your Reciters")
        .navigationBarTitleDisplayMode(.large)
        // The spec's tab bar asks for a magnifier; this is the only screen
        // with a reciter list to search, so this is where it attaches.
        .searchable(text: $query, prompt: "Search reciters")
        .sheet(isPresented: Binding(
            get: { pinnedSheetReciter != nil },
            set: { if !$0 { pinnedSheetReciter = nil } }
        )) {
            if let reciter = pinnedSheetReciter {
                pinSheet(reciter)
            }
        }
        .toolbar {
            // All Surahs is a declared `Route` with nothing else to push it;
            // the list icon lives here because this tab is where browsing
            // the catalogue starts.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    downloadEverything()
                } label: {
                    Image(systemName: "arrow.down.to.line.circle")
                        .imageScale(.large)
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("Download all reciters and Al Shaarawy")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.allSurahs) {
                    Image(systemName: "plus")
                        .imageScale(.large)
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("All surahs")
            }
        }
    }

    private func downloadEverything() {
        for reciter in env.loader.reciters {
            env.downloads.enqueueAll(reciter: reciter.id)
        }
        for episode in env.loader.podcastEpisodes {
            env.downloads.enqueue(reciter: 200, chapter: episode.id)
        }
    }

    // MARK: - Library header

    /// The compact "Recents" row: the left control changes the active filter,
    /// the right one switches between the list and the compact grid.
    private var libraryHeader: some View {
        HStack(spacing: Theme.spacingSm) {
            Menu {
                ForEach(Filter.allCases, id: \.self) { item in
                    Button {
                        filter = item
                    } label: {
                        Label(filterLabel(item), systemImage: item == filter ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: Theme.spacingSm) {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(Theme.textSecondary)
                    Text(filterTitle)
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: Theme.spacingSm)

            Button {
                withAnimation(.easeOut(duration: 0.2)) { isGrid.toggle() }
            } label: {
                Image(systemName: isGrid ? "list.bullet" : "square.grid.2x2")
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isGrid ? "List view" : "Grid view")
        }
        .padding(.top, Theme.spacingSm)
    }

    private var filterTitle: String {
        switch filter {
        case .all: return "Recents"
        case .favorites: return "Favorites"
        case .downloaded: return "Downloaded"
        }
    }

    private func filterLabel(_ item: Filter) -> String {
        switch item {
        case .all: return "Recents"
        case .favorites: return "Favorites \(favoriteCount)"
        case .downloaded: return "Downloaded \(downloadedReciterCount)"
        }
    }

    private var favoriteCount: Int {
        env.settings.favoriteReciterIDs.count
    }

    /// A reciter counts as downloaded once at least one surah is on device.
    private var downloadedReciterCount: Int {
        env.loader.reciters.filter {
            !env.downloads.downloadedChapters(reciter: $0.id).isEmpty
        }.count
    }

    private func isFavorite(_ reciter: Reciter) -> Bool {
        env.settings.favoriteReciterIDs.contains(reciter.id)
    }

    // MARK: - Pin sheet

    private func pinSheet(_ reciter: Reciter) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.spacingMd) {
                HeroImage(reciterID: reciter.id)
                    .frame(width: 64, height: 64)
                    .clipShape(Circle())
                Text(reciter.displayName)
                    .font(Theme.reciterRowName)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: Theme.spacingSm)
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingMd)
            .padding(.bottom, Theme.spacingMd)

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)

            Button {
                togglePin(reciter)
                pinnedSheetReciter = nil
            } label: {
                HStack(spacing: Theme.spacingMd) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: Theme.cardIconSize, weight: .bold))
                        .foregroundStyle(Theme.pinnedGreen)
                    Text(isFavorite(reciter) ? "Unpin artist" : "Pin artist")
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.spacingScreen)
                .padding(.vertical, Theme.spacingMd)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
    }

    private func togglePin(_ reciter: Reciter) {
        let ids = env.settings.favoriteReciterIDs
        env.update { settings in
            if ids.contains(reciter.id) {
                settings.favoriteReciterIDs = ids.filter { $0 != reciter.id }
            } else {
                settings.favoriteReciterIDs = ids + [reciter.id]
            }
        }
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
        let matched = needle.isEmpty ? base : base.filter {
            $0.displayName.lowercased().contains(needle)
                || ($0.arabicName?.contains(needle) ?? false)
        }
        return pinnedFirst(matched)
    }

    /// Favourited reciters stay at the top; within each group the bundle's
    /// order is preserved so the list never jumps when a heart is toggled.
    private func pinnedFirst(_ items: [Reciter]) -> [Reciter] {
        items.enumerated()
            .sorted { left, right in
                let leftPinned = isFavorite(left.element)
                let rightPinned = isFavorite(right.element)
                if leftPinned != rightPinned { return leftPinned }
                return left.offset < right.offset
            }
            .map(\.element)
    }

    // MARK: - List

    private var list: some View {
        LazyVStack(spacing: Theme.spacingMd) {
            ForEach(visibleReciters, id: \.id) { reciter in
                NavigationLink(value: Route.reciterDetail(reciter.id)) {
                    listRow(reciter)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, Theme.spacingSm)
    }

    private func listRow(_ reciter: Reciter) -> some View {
        HStack(spacing: Theme.spacingMd) {
            HeroImage(reciterID: reciter.id)
                .frame(width: Theme.reciterListAvatar,
                       height: Theme.reciterListAvatar)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: Theme.spacingXs) {
                Text(reciter.displayName)
                    .font(Theme.reciterRowName)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isFavorite(reciter) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: Theme.pinIconSize, weight: .bold))
                        .foregroundStyle(Theme.pinnedGreen)
                        .accessibilityLabel("Pinned")
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .reciterLongPress { pinnedSheetReciter = reciter }
        .accessibilityHint("Opens this reciter's surahs. Long press to pin or unpin.")
    }

    // MARK: - Grid

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: Theme.spacingMd) {
            ForEach(visibleReciters, id: \.id) { reciter in
                NavigationLink(value: Route.reciterDetail(reciter.id)) {
                    cell(reciter)
                        .reciterLongPress { pinnedSheetReciter = reciter }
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
