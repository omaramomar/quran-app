import Foundation
@testable import QuranCore

/// Sample data shared by the timing and validation tests.
///
/// `fatihah` mirrors the real shape of Surah Al-Fatihah's timing map:
/// 7 ayahs, milliseconds, strictly ascending, contiguous.
enum Fixtures {

    static let fatihah: [[Int]] = [
        [0,     6300],
        [6300,  16440],
        [16440, 25120],
        [25120, 32440],
        [32440, 43990],
        [43990, 53400],
        [53400, 78410],
    ]

    /// A map with a gap between ayahs, to prove a hole in the timings does not
    /// break lookup — the ayah that last started keeps the highlight rather
    /// than lookup returning nothing.
    static let gapped: [[Int]] = [
        [0,    1000],
        [1500, 2500],
    ]

    /// `n` ayahs of 1000ms each, 100ms of trailing silence.
    static func ranges(_ n: Int) -> [[Int]] {
        (0..<n).map { [$0 * 1000, $0 * 1000 + 900] }
    }

    /// Word segments in the upstream shape: `[wordNumber, startMs, endMs]`.
    /// Contains the restarting-index pattern seen in 2:235 where 18,19,20
    /// appears twice.
    static let restartingSegments: [[Double]] = [
        [16, 0,    400],
        [17, 400,  800],
        [18, 800,  1200],
        [19, 1200, 1600],
        [20, 1600, 2000],
        [18, 2000, 2400],
        [19, 2400, 2800],
        [20, 2800, 3200],
        [21, 3200, 3600],
    ]
}
