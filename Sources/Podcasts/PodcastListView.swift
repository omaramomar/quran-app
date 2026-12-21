import QuranCore
import SwiftUI

/// The complete, ordered Al Shaarawy tafsir collection. These episodes stream
/// from the verified Archive.org set and use the app's existing download and
/// playback machinery through the reserved reciter ID 200.
struct PodcastListView: View {
    @ObservedObject var env: AppEnvironment

    private let podcastReciterID = 200

    private var episodes: [PodcastEpisode] { env.loader.podcastEpisodes }

    var body: some View {
        List {
            Section {
                HStack(spacing: Theme.spacingMd) {
                    Image(systemName: "podcast")
                        .font(.system(size: Theme.podcastHeroSize, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(Theme.podcastPurple))
                    HeroImage(reciterID: podcastReciterID)
                        .frame(width: 64, height: 64)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: Theme.spacingXs) {
                        Text("Sheikh Al Shaarawy")
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text("Tafsir of the Quran · \(episodes.count) episodes")
                            .font(Theme.cardSubtitle)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            Section {
                ForEach(episodes) { episode in
                    HStack(spacing: Theme.spacingSm) {
                        Button {
                            env.play(chapter: episode.id, reciter: podcastReciterID)
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: Theme.navIconSize))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play \(episode.title)")

                        VStack(alignment: .leading, spacing: 2) {
                            Text(episode.title)
                                .font(Theme.cardSubtitle)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text("\(TimeFormat.clock(ms: episode.durationMs)) · \(ByteCountFormatter.string(fromByteCount: Int64(episode.bytes), countStyle: .file))")
                                .font(Theme.timestamp)
                                .foregroundStyle(Theme.textSecondary)
                        }

                        Spacer(minLength: Theme.spacingXs)

                        downloadButton(episode)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.bgPrimary)
        .navigationTitle("Al Shaarawy")
    }

    @ViewBuilder
    private func downloadButton(_ episode: PodcastEpisode) -> some View {
        switch env.downloads.state(reciter: podcastReciterID, chapter: episode.id) {
        case .notDownloaded, .failed:
            Button {
                env.downloads.enqueue(reciter: podcastReciterID, chapter: episode.id)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download \(episode.title)")
        case .queued:
            ProgressView()
        case .downloading(let progress):
            ProgressView(value: progress)
                .frame(width: 44)
        case .downloaded:
            Button {
                env.downloads.remove(reciter: podcastReciterID, chapter: episode.id)
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove download of \(episode.title)")
        }
    }
}
