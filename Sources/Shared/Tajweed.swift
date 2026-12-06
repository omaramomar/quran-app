import Foundation

/// One tajweed rule carried by a run of Quranic text.
///
/// The raw values are the classes Quran.com's `uthmani_tajweed` edition uses,
/// so the bundled file needs no translation table. An unknown class decodes to
/// `nil` — a new upstream rule must degrade to plain text, never to a crash.
public enum TajweedRule: String, CaseIterable, Hashable, Sendable {
    case ghunnah
    /// The edition spells this class `qalaqah`; the name here is the
    /// pronunciation, the raw value is the file's. Without the spelling the
    /// decoder silently drops every qalqalah run to plain text and the key's
    /// turquoise ink never appears.
    case qalqalah = "qalaqah"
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
    /// Not an upstream class. The edition marks sounds, not letters, so the
    /// seven heavy letters are derived from the text itself in
    /// `Tajweed.applyingTafkhim(to:)`; this case lets those runs travel with
    /// the rest of the decoded segments and reach `Theme.tajweed(_:)`.
    case tafkhim

    /// The teaching colour a rule is painted with, or `nil` when the key has
    /// no ink for it.
    ///
    /// Idgham, ikhfa and iqlab are deliberately plain: the legend follows a
    /// pronunciation key that names eight colours, and giving those rules
    /// borrowed hues would make the key lie about what a colour means. They
    /// are still decoded, so switching the key later is a mapping change.
    public var group: TajweedGroup? {
        switch self {
        case .ghunnah, .idghamWithGhunnah:
            return .ghunnah
        case .qalqalah:
            return .qalqalah
        case .maddaNecessary:
            return .maddNecessary
        case .maddaObligatory:
            return .maddObligatory
        case .maddaPermissible:
            return .maddPermissible
        case .maddaNormal:
            return .maddNormal
        case .hamWasl, .laamShamsiyah, .silent:
            return .silent
        case .tafkhim:
            return .tafkhim
        case .ikhfa, .ikhfaShafawi, .iqlab,
             .idghamWithoutGhunnah, .idghamShafawi,
             .idghamMutajanisayn, .idghamMutaqaribayn:
            return nil
        }
    }
}

/// The eight inks of the mushaf key, in legend order: the four madd lengths
/// that carry most of a page, then the sounds, then silence.
public enum TajweedGroup: String, CaseIterable, Hashable, Sendable {
    case maddNecessary
    case maddObligatory
    case maddPermissible
    case maddNormal
    case ghunnah
    case qalqalah
    case tafkhim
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
        return attachingLeadingMarks(segments)
    }

    /// Moves combining marks that open a run back onto the letter they belong
    /// to.
    ///
    /// The edition's spans start at the sound, not at the letter: the madd span
    /// of 1:1 is `ِي`, whose first scalar is the kasra of the preceding ha, and
    /// some madd spans start with the fatha of the letter before the alef. A
    /// renderer that shapes each coloured run on its own gives such a mark no
    /// base — it sits on a dotted circle or floats above the line — and a
    /// colour boundary inside a grapheme also breaks the joining around it.
    /// Moving the mark to the end of the previous run puts the boundary back on
    /// a letter edge. The characters and their order are unchanged; only the
    /// boundary and the ink the mark inherits move.
    static func attachingLeadingMarks(_ segments: [TajweedSegment]) -> [TajweedSegment] {
        var out: [TajweedSegment] = []
        out.reserveCapacity(segments.count)

        for segment in segments {
            var text = segment.text
            var leading = ""
            while let first = text.first, isAttachingMark(first) {
                leading.append(first)
                text.removeFirst()
            }

            guard !leading.isEmpty else {
                out.append(segment)
                continue
            }

            if let previous = out.last {
                // The mark belongs to the previous run's last letter, so it
                // takes that run's ink as well.
                out[out.count - 1] = TajweedSegment(
                    text: previous.text + leading,
                    rule: previous.rule
                )
            } else {
                // Nothing precedes it: the source has the same problem, so
                // keep the characters where they are instead of inventing a
                // letter for them to sit on.
                text = leading + text
            }

            guard !text.isEmpty else { continue }
            out.append(TajweedSegment(text: text, rule: segment.rule))
        }
        return out
    }

    /// True for a grapheme that is only a mark or a joining control.
    ///
    /// A `Character` is an extended grapheme cluster, so "بِ" is one unit and
    /// must not move; "ِ" on its own must.
    private static func isAttachingMark(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .enclosingMark:
                return true
            default:
                // A zero-width joiner at a run edge would break the join just
                // as surely as a mark without a base.
                return scalar.value == 0x200C || scalar.value == 0x200D
            }
        }
    }

    /// Splits the plain runs at the seven heavy letters so they can be painted
    /// as tafkhim, leaving every rule run already in the edition untouched.
    ///
    /// The upstream edition colours sounds, not letters, so tafkhim has no
    /// spans of its own; it is the one rule this app derives. The letters are
    /// خ ص ض غ ط ق ظ, matched on the base scalar: a `Character` in Swift is a
    /// grapheme, so "قَ" is one unit and must still match as qaf.
    ///
    /// Only plain text is split. A qaf that carries qalqalah or a silent letter
    /// inside a madd run already has the more specific instruction, and that
    /// ink wins. Contextual tafkhim of ra and lam is not derived — it needs
    /// grammar the app does not ship — so those letters stay plain.
    public static func applyingTafkhim(to segments: [TajweedSegment]) -> [TajweedSegment] {
        var out: [TajweedSegment] = []
        out.reserveCapacity(segments.count + 8)

        for segment in segments {
            guard segment.rule == nil else {
                out.append(segment)
                continue
            }

            var plain = ""
            var heavy = ""

            func flushPlain() {
                guard !plain.isEmpty else { return }
                out.append(TajweedSegment(text: plain, rule: nil))
                plain = ""
            }

            func flushHeavy() {
                guard !heavy.isEmpty else { return }
                out.append(TajweedSegment(text: heavy, rule: .tafkhim))
                heavy = ""
            }

            for character in segment.text {
                if let scalar = character.unicodeScalars.first,
                   heavyScalars.contains(scalar) {
                    flushPlain()
                    heavy.append(character)
                } else {
                    flushHeavy()
                    plain.append(character)
                }
            }
            flushPlain()
            flushHeavy()
        }
        return out
    }

    /// The letters of isti'la, held full-mouthed. Scalars rather than
    /// `Character`s because the match has to ignore the harakah that is part
    /// of the same grapheme.
    private static let heavyScalars: Set<Unicode.Scalar> = [
        "خ", "ص", "ض", "غ", "ط", "ق", "ظ",
    ]

    /// The ayah with every marker removed. Used for sharing and for the
    /// fallback path when `tajweed.json` is absent.
    public static func plain(_ segments: [TajweedSegment]) -> String {
        segments.map(\.text).joined()
    }
}
