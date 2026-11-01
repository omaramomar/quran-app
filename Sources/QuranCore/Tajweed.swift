import Foundation

/// One tajweed rule carried by a run of Quranic text.
///
/// The raw values are the classes Quran.com's `uthmani_tajweed` edition uses,
/// so the bundled file needs no translation table. An unknown class decodes to
/// `nil` — a new upstream rule must degrade to plain text, never to a crash.
public enum TajweedRule: String, CaseIterable, Hashable, Sendable {
    case ghunnah
    case qalqalah
    case ikhfa
    case ikhfaShafawi = "ikhafa_shafawi"
    case iqlab
    case idghamWithGhunnah = "idgham_ghunnah"
    case idghamWithoutGhunnah = "idgham_wo_ghunnah"
    case idghamShafawi = "idgham_shafawi"
    case idghamMutajanisayn
    case idghamMutaqaribayn
    case maddaNormal = "madda_normal"
    case maddaPermissible = "madda_permissible"
    case maddaNecessary = "madda_necessary"
    case maddaObligatory = "madda_obligatory"
    case hamWasl = "ham_wasl"
    case laamShamsiyah = "laam_shamsiyah"
    case silent = "slnt"

    /// The teaching colour a rule is painted with. Several rules share a
    /// colour on purpose: the mushaf legend explains recitation behaviour,
    /// and seven hues are already at the limit of what a page can carry
    /// without turning the text into a rainbow.
    public var group: TajweedGroup {
        switch self {
        case .ghunnah, .idghamWithGhunnah:
            return .ghunnah
        case .idghamWithoutGhunnah, .idghamShafawi, .idghamMutajanisayn, .idghamMutaqaribayn:
            return .idgham
        case .ikhfa, .ikhfaShafawi:
            return .ikhfa
        case .iqlab:
            return .iqlab
        case .qalqalah:
            return .qalqalah
        case .maddaNormal, .maddaPermissible, .maddaNecessary, .maddaObligatory:
            return .madd
        case .hamWasl, .laamShamsiyah, .silent:
            return .silent
        }
    }
}

public enum TajweedGroup: String, CaseIterable, Hashable, Sendable {
    case madd
    case ghunnah
    case idgham
    case ikhfa
    case iqlab
    case qalqalah
    case silent
}

/// A run of Quranic text and the rule that colours it (`nil` = plain text).
public struct TajweedSegment: Hashable, Sendable {
    public let text: String
    public let rule: TajweedRule?

    public init(text: String, rule: TajweedRule?) {
        self.text = text
        self.rule = rule
    }
}

/// Decoder for the compact tajweed payload in `QuranData/tajweed.json`.
///
/// Encoded runs look like `\u{1}<rule index>\u{2}text\u{3}`; everything outside
/// a run is plain. The format is produced by `Scripts/fetch_tajweed.py`, which
/// documents why the edition's own characters are stored rather than offsets
/// into `ayahs.json`: the two orthographies differ on some verses.
public enum Tajweed {

    /// Splits one encoded ayah into coloured and plain runs, in reading order.
    ///
    /// Malformed markers are treated as text (an index that does not resolve
    /// leaves the run plain) so a corrupt file shortens the colours, not the
    /// Quran.
    public static func segments(from encoded: String, rules: [String]) -> [TajweedSegment] {
        var segments: [TajweedSegment] = []
        var text = ""
        var digits = ""
        var rule: TajweedRule?
        var readingIndex = false

        func flush() {
            guard !text.isEmpty else { return }
            segments.append(TajweedSegment(text: text, rule: rule))
            text = ""
        }

        for character in encoded {
            switch character {
            case "\u{1}":
                flush()
                digits = ""
                readingIndex = true
            case "\u{2}":
                readingIndex = false
                if let index = Int(digits), rules.indices.contains(index) {
                    rule = TajweedRule(rawValue: rules[index])
                } else {
                    rule = nil
                }
            case "\u{3}":
                flush()
                rule = nil
            default:
                if readingIndex {
                    digits.append(character)
                } else {
                    text.append(character)
                }
            }
        }
        // A truncated final run is still the Quran: emit what was read.
        flush()
        return segments
    }

    /// The ayah with every marker removed. Used for sharing and for the
    /// fallback path when `tajweed.json` is absent.
    public static func plain(_ segments: [TajweedSegment]) -> String {
        segments.map(\.text).joined()
    }
}
