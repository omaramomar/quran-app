import XCTest
@testable import QuranCore

final class PodcastTests: XCTestCase {
    private var data: Data {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try! Data(contentsOf: root
            .appendingPathComponent("Resources/QuranData/podcasts.json"))
    }

    func testCompleteOrderedCollection() throws {
        let episodes = try PodcastCatalog.decode(data)
        XCTAssertEqual(episodes.count, 53)
        XCTAssertEqual(episodes.map(\.id), Array(1...53))
        XCTAssertEqual(episodes.first?.title, "000 Intro")
        XCTAssertEqual(episodes.last?.title, "061 To 114")
    }

    func testEveryEpisodeHasVerifiedSourceAndDuration() throws {
        for episode in try PodcastCatalog.decode(data) {
            XCTAssertTrue(episode.audioURL.hasPrefix(
                "https://archive.org/download/tafsir-alquran-alshaaarawi/"
            ), episode.title)
            XCTAssertGreaterThan(episode.bytes, 0, episode.title)
            XCTAssertGreaterThan(episode.durationMs, 0, episode.title)
            XCTAssertEqual(episode.format, "mp3")
        }
    }
}
