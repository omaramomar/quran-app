import Foundation

/// Executable encoding of the upstream data landmines in spec 2.1.
///
/// The Python pipeline applies these same rules at build time so broken data
/// never ships; the Swift side re-checks on decode so a corrupted bundle
/// degrades into a visible error instead of a wrong highlight.
public enum Validation {

    public enum Error: Swift.Error, Equatable, CustomStringConvertible {
        case countMismatch(got: Int, want: Int)
        case emptyAudio
        case nonPositiveRange(at: Int)
        case nonAscending(at: Int)
        case malformedRange(at: Int)

        public var description: String {
            switch self {
            case .countMismatch(let got, let want):
                return "timing count \(got) != verses_count \(want)"
            case .emptyAudio:
                return "audio file is empty (file_size=0)"
            case .nonPositiveRange(let at):
                return "ayah \(at + 1) has end <= start"
            case .nonAscending(let at):
                return "ayah \(at + 1) starts before the previous ayah"
            case .malformedRange(let at):
                return "ayah \(at + 1) range is not [start, end]"
            }
        }
    }

    /// `ranges[i]` must be `[start, end]` with `start < end`, ascending *starts*
    /// across `i`, and exactly `versesCount` entries long.
    ///
    /// Ranges are allowed to overlap: real upstream timestamps overlap by a few
    /// milliseconds (6124 instances in the shipped bundle), so only starts must
    /// ascend. Rejecting overlap would fail to decode data that is already
    /// known to be good.
    public static func validate(ranges: [[Int]], versesCount: Int) throws {
        guard ranges.count == versesCount else {
            throw Error.countMismatch(got: ranges.count, want: versesCount)
        }
        for (index, range) in ranges.enumerated() {
            guard range.count == 2 else { throw Error.malformedRange(at: index) }
            guard range[1] > range[0] else {
                throw Error.nonPositiveRange(at: index)
            }
            if index > 0, range[0] < ranges[index - 1][0] {
                throw Error.nonAscending(at: index)
            }
        }
    }

    /// A zero-byte file is the signature of a broken upstream recitation —
    /// recitation 12 returns these for every chapter (spec 2.1).
    public static func validate(fileSize: Int64) throws {
        guard fileSize > 0 else { throw Error.emptyAudio }
    }
}
