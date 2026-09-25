import XCTest
@testable import QuranCore

final class DownloadStateTests: XCTestCase {

    func testInitialStateIsNotDownloaded() {
        XCTAssertEqual(DownloadState.notDownloaded, .notDownloaded)
        XCTAssertFalse(DownloadState.notDownloaded.isDownloaded)
    }

    func testHappyPathQueueStartProgressFinish() {
        var state = DownloadState.notDownloaded
        state = state.applying(.queued)
        XCTAssertEqual(state, .queued)

        state = state.applying(.started)
        XCTAssertEqual(state, .downloading(progress: 0))

        state = state.applying(.progress(0.42))
        XCTAssertEqual(state, .downloading(progress: 0.42))

        state = state.applying(.finished(bytes: 1234))
        XCTAssertEqual(state, .downloaded(bytes: 1234))
        XCTAssertTrue(state.isDownloaded)
    }

    func testProgressNeverGoesBackwards() {
        // URLSession callbacks can arrive out of order; the bar must not jump back.
        let state = DownloadState.downloading(progress: 0.8)
            .applying(.progress(0.2))
        XCTAssertEqual(state, .downloading(progress: 0.8))
    }

    func testProgressNeverExceedsOne() {
        let state = DownloadState.downloading(progress: 0)
            .applying(.progress(1.7))
        XCTAssertEqual(state, .downloading(progress: 1.0))
    }

    func testNegativeProgressIsClampedToZero() {
        let state = DownloadState.downloading(progress: 0.5)
            .applying(.progress(-1))
        XCTAssertEqual(state, .downloading(progress: 0.5))
    }

    func testQueuedPlusProgressMeansDownloadingStarted() {
        let state = DownloadState.queued.applying(.progress(0.1))
        XCTAssertEqual(state, .downloading(progress: 0.1))
    }

    func testFailureFromActiveStates() {
        XCTAssertEqual(DownloadState.queued.applying(.failed("boom")), .failed(reason: "boom"))
        XCTAssertEqual(DownloadState.downloading(progress: 0.5).applying(.failed("boom")),
                       .failed(reason: "boom"))
    }

    func testRetryClearsFailure() {
        XCTAssertEqual(DownloadState.failed(reason: "boom").applying(.queued), .queued)
    }

    func testFinishedWhileNotQueuedIsIgnored() {
        // A stale completion callback must not mark an unstarted item as done.
        XCTAssertEqual(DownloadState.notDownloaded.applying(.finished(bytes: 1)),
                       .notDownloaded)
    }

    func testDeleteResetsToNotDownloaded() {
        XCTAssertEqual(DownloadState.downloaded(bytes: 9).applying(.deleted), .notDownloaded)
        XCTAssertEqual(DownloadState.downloading(progress: 0.3).applying(.deleted),
                       .notDownloaded)
        XCTAssertEqual(DownloadState.failed(reason: "x").applying(.deleted), .notDownloaded)
    }

    func testDownloadedIsTerminalUntilDeleted() {
        let state = DownloadState.downloaded(bytes: 9)
        XCTAssertEqual(state.applying(.progress(0.5)), .downloaded(bytes: 9))
        XCTAssertEqual(state.applying(.queued), .downloaded(bytes: 9))
        XCTAssertEqual(state.applying(.failed("late")), .downloaded(bytes: 9))
    }

    func testLateProgressAfterDeleteDoesNotResurrectTheDownload() {
        let state = DownloadState.downloading(progress: 0.5)
            .applying(.deleted)
            .applying(.progress(0.9))
        XCTAssertEqual(state, .notDownloaded)
    }

    func testStartFromIdleIsIgnored() {
        XCTAssertEqual(DownloadState.notDownloaded.applying(.started), .notDownloaded)
    }

    func testProgressValueIsZeroUnlessActive() {
        XCTAssertEqual(DownloadState.downloading(progress: 0.3).progress, 0.3)
        XCTAssertEqual(DownloadState.downloaded(bytes: 10).progress, 0)
        XCTAssertEqual(DownloadState.queued.progress, 0)
    }
}
