import Foundation

/// One Al Shaarawy tafsir episode. These are ordered podcast-style files, not
/// Quran recitations, so the app keeps them separate from `Reciter` and from
/// synced ayah text.
public struct PodcastEpisode: Codable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let number: Int
    public let audioURL: String
    public let bytes: Int
    public let durationMs: Int
    public let format: String

    private enum CodingKeys: String, CodingKey {
        case id, title, number, bytes, format
        case audioURL = "audio_url"
        case durationMs = "duration_ms"
    }
}

public enum PodcastCatalog {
    public static func decode(_ data: Data) throws -> [PodcastEpisode] {
        try JSONDecoder().decode([PodcastEpisode].self, from: data)
    }
}
