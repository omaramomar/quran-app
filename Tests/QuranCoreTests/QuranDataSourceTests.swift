import XCTest
@testable import QuranCore

final class QuranDataSourceTests: XCTestCase {

    private func data(_ utf8: String) -> Data { Data(utf8.utf8) }

    // MARK: chapters

    func testDecodesChaptersFixture() throws {
        let json = """
        [{"id":1,"name_simple":"Al-Fatihah","name_arabic":"الفاتحة",
          "translated_name":"The Opener","verses_count":7,
          "revelation_place":"makkah","pages":[1,1]}]
        """
        let out = try QuranDataSource.chapters(from: data(json))
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].nameSimple, "Al-Fatihah")
        XCTAssertEqual(out[0].versesCount, 7)
        XCTAssertEqual(out[0].translatedName, "The Opener")
        XCTAssertEqual(out[0].pages, [1, 1])
    }

    func testDecodesRecitersFixture() throws {
        let json = """
        [{"id":7,"name":"Mishari Rashid al-`Afasy","style":"Murattal"}]
        """
        let out = try QuranDataSource.reciters(from: data(json))
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].id, 7)
        XCTAssertEqual(out[0].style, "Murattal")
    }

    // MARK: timings

    func testDecodesTimingsFixture() throws {
        let json = """
        {"audio_url":"https://x/1.mp3","ranges":[[0,6300],[6300,16440]]}
        """
        let out = try QuranDataSource.timings(from: data(json))
        XCTAssertEqual(out.ranges.count, 2)
        XCTAssertEqual(out.audioURL, "https://x/1.mp3")
        XCTAssertEqual(out.ayahCount, 2)
        XCTAssertEqual(out.durationMs, 16440)
    }

    func testTimingCountMismatchAgainstVerseCountIsRejected() {
        let json = """
        {"audio_url":"https://x/1.mp3","ranges":[[0,6300]]}
        """
        XCTAssertThrowsError(
            try QuranDataSource.timings(from: self.data(json), versesCount: 7)
        ) {
            XCTAssertEqual($0 as? Validation.Error, .countMismatch(got: 1, want: 7))
        }
    }

    func testValidTimingAgainstVerseCountPasses() throws {
        let json = """
        {"audio_url":"https://x/1.mp3","ranges":[[0,6300],[6300,16440]]}
        """
        XCTAssertNoThrow(
            try QuranDataSource.timings(from: self.data(json), versesCount: 2)
        )
    }

    // MARK: verses

    func testDecodesVersesFixture() throws {
        let json = """
        {"1":["In the name of Allah...","Praise be to Allah..."]}
        """
        let out = try QuranDataSource.verses(from: data(json))
        XCTAssertEqual(out[1]?.count, 2)
        XCTAssertEqual(out[1]?[1], "Praise be to Allah...")
    }

    // MARK: reciter timings

    func testDecodesWholeReciterTimings() throws {
        let json = """
        {"1":{"audio_url":"https://x/1.mp3","ranges":[[0,6300]]},
         "2":{"audio_url":"https://x/2.mp3","ranges":[[0,100],[100,200]]}}
        """
        let out = try QuranDataSource.reciterTimings(from: data(json))
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[1]?.audioURL, "https://x/1.mp3")
        XCTAssertEqual(out[2]?.ranges.count, 2)
    }

    // MARK: word segments

    func testSegmentsDecodesRoundTrip() throws {
        let original = WordSegments(
            reciter: 2,
            chapters: [1: [[[1, 0, 400], [2, 400, 800]], [[1, 0, 300]]]]
        )
        let decoded = try QuranDataSource.segments(from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
    }

    func testSegmentsRejectMissingField() {
        // `reciter` is what the loader checks the request against, so a file
        // without it must be rejected outright rather than decoded to 0 and
        // then matched against reciter 0.
        XCTAssertThrowsError(try QuranDataSource.segments(from: data("{\"chapters\":{}}")))
        XCTAssertThrowsError(try QuranDataSource.segments(from: data("{\"reciter\":2}")))
    }

    func testSegmentsIntKeysDecodeFromStringKeys() throws {
        // JSON object keys are strings; chapter ids must come back as Int
        // keys or every lookup below silently misses.
        let json = """
        {"reciter":2,"chapters":{"2":[[[1,0,100],[2,100,200]]],"114":[[[1,0,50]]]}}
        """
        let out = try QuranDataSource.segments(from: data(json))
        XCTAssertEqual(out.reciter, 2)
        XCTAssertEqual(out.chapters.count, 2)
        XCTAssertEqual(out.chapters[2]?.count, 1)
        XCTAssertEqual(out.chapters[2]?[0], [[1, 0, 100], [2, 100, 200]])
        XCTAssertEqual(out.chapters[114], [[[1, 0, 50]]])
    }

    // MARK: failure modes

    func testTruncatedJSONThrowsInsteadOfReturningEmpty() {
        XCTAssertThrowsError(try QuranDataSource.chapters(from: data("[{\"id\":1,")))
    }

    func testWrongShapeThrowsInsteadOfReturningEmpty() {
        XCTAssertThrowsError(try QuranDataSource.chapters(from: data("[1,2,3]")))
        XCTAssertThrowsError(try QuranDataSource.timings(from: data("{}")))
    }
}
