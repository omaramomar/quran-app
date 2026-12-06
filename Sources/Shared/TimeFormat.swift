import Foundation

public enum TimeFormat {
    /// Seconds to a clock label: `0:00`, `7:48`, `1:33:12`.
    ///
    /// Negative input renders as `0:00` rather than `-1:-1`, because a stalled
    /// stream can briefly report a negative elapsed value.
    public static func clock(seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return "\(hours):\(pad(minutes)):\(pad(secs))"
        }
        return "\(minutes):\(pad(secs))"
    }

    /// Milliseconds to a clock label — the native unit of the timing maps.
    public static func clock(ms: Int) -> String {
        clock(seconds: ms / 1000)
    }

    private static func pad(_ n: Int) -> String {
        n < 10 ? "0\(n)" : "\(n)"
    }
}
