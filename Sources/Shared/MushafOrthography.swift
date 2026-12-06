import Foundation

/// Spelling choices that let the bundled face draw the edition's text.
///
/// This is not an edit to the Quranic text. The decoder, the bundle and every
/// test keep the edition's own code points; only the string handed to CoreText
/// changes, and only where the face has no glyph for what the edition wrote.
public enum MushafOrthography {

    /// Spell U+0672 as U+0670 on the page.
    ///
    /// The tajweed edition writes the small alef above a letter as U+0672
    /// (ARABIC LETTER ALEF WITH WAVY HAMZA ABOVE) in 1,561 places. To Unicode
    /// that is a base letter, not a mark, so a shaper gives it a base's advance
    /// and its own cluster — and this face draws it as a 0.7 em ornamental
    /// ring, a placeholder rather than the Mushaf's dagger alef. Inside a yellow
    /// madda run that ring is a large yellow circle in the middle of a word.
    ///
    /// The same publisher's plain Uthmani text writes those exact words with
    /// U+0670 (ARABIC LETTER SUPERSCRIPT ALEF) — the combining dagger alef this
    /// face implements, zero advance, positioned above its base by the font's
    /// GPOS. Where the edition has `U+0672 U+0653`, the alias yields
    /// `U+0670 U+0653`, which composes into `uni0670_uni0653`, the dagger alef
    /// with the maddah the Mushaf prints. The dagger-alef counts of the two
    /// editions agree verse by verse across all 6,236 ayahs.
    ///
    /// The consequence is bigger than one glyph: U+0672 currently takes a full
    /// advance and interrupts the cursive join, so as U+0670 the word reflows
    /// into its joined Mushaf form. That is safe here only because colour is
    /// never a CoreText attribute — the whole surah is one shaped paragraph —
    /// so a colour segment that ends in marks is not shaped on its own.
    public static func presentingDaggerAlefs(_ text: String) -> String {
        guard text.unicodeScalars.contains("\u{0672}") else { return text }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            // Scalar-level, not `replacingOccurrences`: Foundation's search
            // matches whole grapheme clusters, and a dagger alef carrying a
            // maddah is one cluster. Measured on this edition, that call
            // silently left all 55 such verses unchanged.
            out.append(scalar == "\u{0672}" ? "\u{0670}" : scalar)
        }
        return String(out)
    }

    /// Spell the small high zero the way the same publisher's plain edition
    /// spells it.
    ///
    /// `uthmani_tajweed` writes U+06DF (ARABIC SMALL HIGH ROUNDED ZERO) in 66
    /// places. The HAFS face's own orthography uses U+06E0 (ARABIC SMALL HIGH
    /// UPRIGHT RECTANGULAR ZERO) for that sign; U+06DF is one of the code
    /// points it maps to a placeholder outline instead of drawing. The plain
    /// edition puts U+06E0 where the tajweed edition puts U+06DF in all 66
    /// places, and U+06E0 is a real zero-advance mark with GPOS anchors in
    /// this face. The two code points are shape conventions for the same
    /// recitation sign, so this is a respelling, not an edit to the text.
    public static func presentingSmallHighZero(_ text: String) -> String {
        guard text.unicodeScalars.contains("\u{06DF}") else { return text }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            out.append(scalar == "\u{06DF}" ? "\u{06E0}" : scalar)
        }
        return String(out)
    }

    /// Spell the small low seen the way the same publisher's plain edition
    /// spells it.
    ///
    /// The tajweed edition writes U+06E3 (ARABIC SMALL LOW SEEN) once, in
    /// 52:37 (`ٱلْمُصَۣيْطِرُونَ`); this face maps it to a placeholder outline.
    /// The publisher's QPC Hafs text spells that word with U+06DC (ARABIC
    /// SMALL HIGH SEEN), a real zero-advance mark here, so the page presents
    /// the sign with that code point. Both are the same recitation sign; the
    /// position of the mark is fixed by the face's GPOS.
    public static func presentingSmallSeen(_ text: String) -> String {
        guard text.unicodeScalars.contains("\u{06E3}") else { return text }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            out.append(scalar == "\u{06E3}" ? "\u{06DC}" : scalar)
        }
        return String(out)
    }

    /// Spell the empty-centre high stop the way the same publisher's plain
    /// edition spells it.
    ///
    /// The tajweed edition writes U+06EB (ARABIC EMPTY CENTRE HIGH STOP) once,
    /// in 12:11 (`تَأْمَ۫نَّا`); this face maps it to a placeholder outline.
    /// The publisher's QPC Hafs text spells that word with U+06EC (ARABIC
    /// ROUNDED HIGH STOP WITH FILLED CENTRE), a real high stop in this face.
    /// The alias is the publisher's own spelling for the same waqf sign; only
    /// the page string changes, never the bundled text.
    public static func presentingHighStop(_ text: String) -> String {
        guard text.unicodeScalars.contains("\u{06EB}") else { return text }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            out.append(scalar == "\u{06EB}" ? "\u{06EC}" : scalar)
        }
        return String(out)
    }

    /// Every respelling the bundled face needs, applied once to a run before
    /// it is assembled into the page.
    ///
    /// Every replacement is one UTF-16 unit for one, so the per-unit ink
    /// array cannot shift; all are scalar-level, so a mark carrying another
    /// mark is rewritten without splitting the cluster.
    public static func presentingSupportedMarks(_ text: String) -> String {
        presentingHighStop(
            presentingSmallSeen(
                presentingSmallHighZero(
                    presentingDaggerAlefs(text)
                )
            )
        )
    }
}
