import CoreText
import QuranCore
import SwiftUI
import UIKit

/// One word of a line, shaped on its own and placed by us.
///
/// A word is the largest unit Arabic can be shaped in without changing it:
/// cursive joins and mark attachment never cross a space, so shaping each
/// word separately is the same shaping the whole line would have had. What
/// changes is who decides the order. The line is placed right to left by
/// `MushafTextLayout`, so the page reads correctly even if CoreText resolves
/// the paragraph's base direction the other way.
struct MushafWordLine {
    let line: CTLine
    /// Left edge of the word inside the slice.
    let x: CGFloat
    /// UTF-16 offset of the word in the paragraph. A word's `CTLine` numbers
    /// its glyphs from zero, so this is what maps a glyph back to its ink.
    let start: Int
    /// Number of tatweel glyphs to insert after each shaped glyph. Drawn at
    /// paint time, so CoreText's attributed string is never rebuilt.
    let kashida: [Int]
    /// Extra advance the inserted glyphs add to this word.
    let extraWidth: CGFloat
}

/// One line of laid-out Arabic, ready to draw on its page.
///
/// `baseline` is measured down from the top of the slice, so the drawing view
/// never has to know where the slice sits in the surah.
struct MushafGlyphLine {
    let line: CTLine
    let x: CGFloat
    let baseline: CGFloat
    let words: [MushafWordLine]
}

/// A page of a surah: the lines that fit between two of the paragraph's own
/// line breaks.
///
/// A slice is part of one paragraph, not a paragraph of its own. The reader
/// lays a whole surah out once and cuts it here, which is what keeps the text
/// flowing: the next slice starts exactly where the next line would have
/// started, at the same width, with the same attributes, so it re-wraps
/// identically. Nothing is repeated, split, or spaced twice.
///
/// The stored `CTLine`s are immutable and safe to draw from another thread;
/// they are built off the main actor and only handed to a view afterwards.
final class MushafTextSlice: @unchecked Sendable {
    let index: Int
    let lines: [MushafGlyphLine]
    let height: CGFloat
    /// The slice's characters, for VoiceOver. Read page by page, which is
    /// closer to the old per-ayah behaviour than one 50,000-character element.
    let plainText: String
    /// One ink per UTF-16 unit of this page, starting at `colorBase`. Drawing
    /// looks the colour up by glyph, so no colour ever becomes a CoreText run
    /// boundary.
    ///
    /// The array is cut to the page rather than shared with the whole surah.
    /// Al-Baqarah is about twenty-five thousand characters and some two hundred
    /// pages; keeping the surah's full array in every page would hold millions
    /// of colours for text the reader is not looking at.
    let colors: [UIColor]
    /// UTF-16 offset in `source` of `colors[0]`. CoreText reports glyph string
    /// indices against the paragraph, so the lookup subtracts this.
    let colorBase: Int
    /// The paragraph the lines were cut from. The lines carry their own runs,
    /// but keeping the string alive means their attributes can never be the
    /// thing that goes away first.
    let source: NSAttributedString
    /// The canonical mushaf page this slice belongs to, from the ayah data.
    let pageNumber: Int
    /// Page that ended just above this slice — the number printed at the foot
    /// of the page, between the two hairlines.
    let previousPageNumber: Int?

    init(
        index: Int,
        lines: [MushafGlyphLine],
        height: CGFloat,
        plainText: String,
        colors: [UIColor],
        colorBase: Int,
        source: NSAttributedString,
        pageNumber: Int,
        previousPageNumber: Int?
    ) {
        self.index = index
        self.lines = lines
        self.height = height
        self.plainText = plainText
        self.colors = colors
        self.colorBase = colorBase
        self.source = source
        self.pageNumber = pageNumber
        self.previousPageNumber = previousPageNumber
    }
}

/// Lays out a surah with CoreText and cuts it into pages.
///
/// This exists because a surah is a single continuous paragraph, and one
/// `Text` holding fifty thousand characters inside a lazy scroll view is a
/// hundred screens tall: the scroll view cannot estimate it, the renderer is
/// asked for a canvas no device will show, and the page after the first ayah
/// goes blank. Bounded pages keep every row the size of a screen while the
/// text itself stays one uninterrupted run.
enum MushafTextLayout {

    /// Lays `verses` out at `width` and returns pages no taller than
    /// `maxPageHeight`.
    ///
    /// `width` must be the width the slices will be drawn at — the cut points
    /// come from the line breaks at that width.
    static func slices(
        verses: [[TajweedSegment]],
        textSize: Double,
        width: CGFloat,
        maxPageHeight: CGFloat,
        showsTajweed: Bool,
        showsAyahNumbers: Bool = true,
        alignment: NSTextAlignment = .right,
        pageNumbers: [Int]? = nil
    ) -> [MushafTextSlice] {
        guard width > 0, maxPageHeight > 0 else { return [] }

        // `.justified` never reaches CoreText. It is the one setting that can
        // re-order a right-to-left line, so a caller that asks for it gets the
        // right-aligned page instead of a corrupted one.
        let alignment = alignment == .justified ? .right : alignment

        guard let ink = attributed(
            verses,
            textSize: textSize,
            showsTajweed: showsTajweed,
            showsAyahNumbers: showsAyahNumbers,
            alignment: alignment
        ) else { return [] }
        let text = ink.text
        let verseStarts = ink.verseStarts
        let space = spaceAdvance(of: ink.font)
        guard text.length > 0,
              ink.colors.count == text.length,
              canRender(text.string, font: ink.font)
        else { return [] }

        let framesetter = CTFramesetterCreateWithAttributedString(text)
        var fitRange = CFRange()
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: width, height: 1_000_000),
            &fitRange
        )
        guard fit.height > 0 else { return [] }

        // The frame is made taller than the text so the last line can never be
        // dropped for rounding; the extra slack sits below the text and is not
        // part of any page.
        let frameHeight = ceil(fit.height) + 64
        let path = CGPath(
            rect: CGRect(x: 0, y: 0, width: width, height: frameHeight),
            transform: nil
        )
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: 0),
            path,
            nil
        )

        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else {
            return []
        }

        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        // Right-to-left, right-aligned, never justified. A justified line
        // stretches the space between words far beyond the face's own space
        // advance; in Arabic that is not typesetting, it is a row of isolated
        // words. The line breaks themselves come from CoreText, which wraps
        // at word boundaries and never splits a word.
        //
        // One ascent for the whole paragraph: a per-line ascent makes the
        // baseline jitter whenever one line happens to carry a taller mark.
        // The page reserves the tallest box for every line.
        var tops: [CGFloat] = []
        var ascents: [CGFloat] = []
        var bottoms: [CGFloat] = []
        tops.reserveCapacity(lines.count)
        ascents.reserveCapacity(lines.count)
        bottoms.reserveCapacity(lines.count)
        var descents: [CGFloat] = []
        descents.reserveCapacity(lines.count)
        for (index, line) in lines.enumerated() {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            ascents.append(ascent)
            descents.append(descent + leading)
        }
        let uniformAscent = ascents.max() ?? 0
        let uniformDescent = descents.max() ?? 0
        for (index, _) in lines.enumerated() {
            let top = frameHeight - origins[index].y - uniformAscent
            tops.append(top)
            bottoms.append(top + uniformAscent + uniformDescent)
        }

        // Normalise so the paragraph starts at zero: the first line's leading
        // is the layout's, not the reader's.
        guard let rawTop = tops.first else { return [] }
        tops = tops.map { $0 - rawTop }
        bottoms = bottoms.map { $0 - rawTop }

        let totalHeight = max(fit.height - rawTop, bottoms[lines.count - 1])
        // A real mushaf turns the page at the ayah the data says it does,
        // not wherever the current font happens to run out of room. Break a
        // slice when the canonical page changes, or when it grows past the
        // viewport, whichever comes first.
        func page(for lineIndex: Int) -> Int {
            let location = CTLineGetStringRange(lines[lineIndex]).location
            var ayah = 0
            for i in verseStarts.indices where verseStarts[i] <= location {
                ayah = i
            }
            return pageNumbers?.indices.contains(ayah) == true
                ? pageNumbers![ayah] : lineIndex + 1
        }
        let ranges: [Range<Int>]
        if pageNumbers != nil, !lines.isEmpty {
            var result: [Range<Int>] = []
            var start = 0
            for index in 1..<lines.count {
                if page(for: index) != page(for: start)
                    || tops[index] - tops[start] > maxPageHeight {
                    result.append(start..<index)
                    start = index
                }
            }
            result.append(start..<lines.count)
            ranges = result
        } else {
            ranges = MushafPagination.pages(
                lineTops: tops.map(Double.init),
                totalHeight: Double(totalHeight),
                maxHeight: Double(maxPageHeight)
            )
        }

        let pageOfSlice = ranges.map { page(for: $0.lowerBound) }
        var slices: [MushafTextSlice] = []
        slices.reserveCapacity(ranges.count)
        for (pageIndex, range) in ranges.enumerated() {
            let top = tops[range.lowerBound]
            let bottom = range.upperBound < tops.count
                ? tops[range.upperBound]
                : totalHeight

            var glyphLines: [MushafGlyphLine] = []
            glyphLines.reserveCapacity(range.count)
            var startCharacter: CFIndex?
            var endCharacter: CFIndex?
            for index in range {
                if startCharacter == nil {
                    startCharacter = CTLineGetStringRange(lines[index]).location
                }
                let line = lines[index]
                // CoreText already placed every line inside the frame: a
                // justified Mushaf line starts at the measure's left edge and
                // fills it, the paragraph's last line hangs from the right, and
                // the centred bismillah sits where it was put. Recomputing an
                // origin the engine has already set would move the line, so
                // only the right-aligned case is measured once more, where the
                // frame and the slice can differ by a rounding point.
                let lineWidth = CGFloat(
                    CTLineGetTypographicBounds(line, nil, nil, nil)
                )
                let x: CGFloat
                if alignment == .right {
                    x = max(0, width - lineWidth)
                } else {
                    x = origins[index].x
                }
                glyphLines.append(
                    MushafGlyphLine(
                        line: line,
                        x: x,
                        // The stored top is the line's box; the baseline sits
                        // one ascent below it. Adding it back is what keeps the
                        // first line of a page from being drawn at its very
                        // top edge, with the ascenders clipped away.
                        baseline: tops[index] - top + uniformAscent,
                        // The words are placed right to left from the line's
                        // right edge, so where CoreText put the line — and
                        // which way it resolved the paragraph — cannot turn
                        // the page around.
                        words: wordLines(
                            of: line,
                            source: text,
                            font: ink.font,
                            leftEdge: 0,
                            rightEdge: x + lineWidth,
                            space: space,
                            justify: alignment == .right
                        )
                    )
                )
            }
            if range.upperBound < tops.count {
                endCharacter = CTLineGetStringRange(lines[range.upperBound]).location
            } else {
                endCharacter = text.length
            }

            let start = startCharacter ?? 0
            let length = max(0, (endCharacter ?? text.length) - start)
            let plain = (text.string as NSString)
                .substring(with: NSRange(location: start, length: length))
            let colorEnd = min(start + length, ink.colors.count)
            let pageColors = start < colorEnd
                ? Array(ink.colors[start..<colorEnd])
                : []

            slices.append(
                MushafTextSlice(
                    index: pageIndex,
                    lines: glyphLines,
                    height: max(bottom - top, 1),
                    plainText: plain,
                    colors: pageColors,
                    colorBase: start,
                    source: text,
                    pageNumber: pageOfSlice[pageIndex],
                    previousPageNumber: pageIndex > 0 ? pageOfSlice[pageIndex - 1] : nil
                )
            )
        }
        return slices
    }

    /// Splits `line` into words and lays them out from `rightEdge` leftwards.
    ///
    /// This is the one place the page's reading order is decided, and it is
    /// decided here rather than by the paragraph's base direction. A word is
    /// laid out by CoreText — joins and marks never cross a space, so shaping
    /// it alone is the same shaping the whole line would have had — but the
    /// words themselves are placed right to left, which is the order the page
    /// must read in. A line CoreText resolved left to right therefore cannot
    /// be drawn that way.
    private static func wordLines(
        of line: CTLine,
        source: NSAttributedString,
        font: UIFont,
        leftEdge: CGFloat,
        rightEdge: CGFloat,
        space: CGFloat,
        justify: Bool
    ) -> [MushafWordLine] {
        let range = CTLineGetStringRange(line)
        guard range.location >= 0, range.length > 0 else { return [] }

        let characters = source.string as NSString
        let end = range.location + range.length
        var tokens: [(line: CTLine, width: CGFloat, start: Int)] = []
        var index = range.location

        while index < end {
            while index < end, isWordSeparator(characters.character(at: index)) {
                index += 1
            }
            guard index < end else { break }

            let start = index
            while index < end, !isWordSeparator(characters.character(at: index)) {
                index += 1
            }

            let word = source.attributedSubstring(
                from: NSRange(location: start, length: index - start)
            )
            let wordLine = CTLineCreateWithAttributedString(word)
            let width = CGFloat(
                CTLineGetTypographicBounds(wordLine, nil, nil, nil)
            )
            tokens.append((wordLine, width, start))
        }
        guard !tokens.isEmpty else { return [] }

        let inked = tokens.reduce(0) { $0 + $1.width }
        let gaps = space * CGFloat(tokens.count - 1)
        let shortfall = (rightEdge - leftEdge) - inked - gaps
        let (_, tatweelAdvance) = tatweelMetrics(of: font)

        // Find joining pairs where kashida can be drawn without touching
        // tashkeel, non-joining letters, rosettes or the Allah ligature.
        var eligible: [(Int, Int)] = []   // (token, glyph boundary)
        for (tokenIndex, token) in tokens.enumerated() {
            guard let runs = CTLineGetGlyphRuns(token.line) as? [CTRun],
                  let run = runs.first else { continue }
            let count = CTRunGetGlyphCount(run)
            guard count > 1 else { continue }
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetStringIndices(run, CFRange(location: 0, length: count), &indices)
            let digitStart = isDigit(characters.character(at: token.start))
            for glyph in 0..<(count - 1) {
                let boundary = token.start + Int(indices[glyph + 1])
                guard boundary > token.start, boundary <= end else { continue }
                guard kashidaIsSafe(
                    in: characters, boundary: boundary,
                    wordStartsWithDigit: digitStart
                ) else { continue }
                eligible.append((tokenIndex, glyph + 1))
            }
        }

        var kashida = tokens.map { token -> [Int] in
            guard let runs = CTLineGetGlyphRuns(token.line) as? [CTRun],
                  let run = runs.first else { return [] }
            return [Int](repeating: 0, count: CTRunGetGlyphCount(run))
        }
        if justify, shortfall > 1, tatweelAdvance > 0, !eligible.isEmpty {
            let wanted = min(
                Int((shortfall / tatweelAdvance).rounded()),
                eligible.count * 3
            )
            for (slot, (tokenIndex, glyph)) in eligible.enumerated() {
                guard slot < wanted else { break }
                var total = 0
                for k in slot..<wanted where k % eligible.count == slot {
                    total += 1
                }
                if glyph < kashida[tokenIndex].count {
                    kashida[tokenIndex][glyph] = total
                }
            }
        }

        var words: [MushafWordLine] = []
        words.reserveCapacity(tokens.count)
        var cursor = rightEdge
        for (tokenIndex, token) in tokens.enumerated() {
            let extra = CGFloat(kashida[tokenIndex].reduce(0, +)) * tatweelAdvance
            cursor -= token.width + extra
            words.append(
                MushafWordLine(
                    line: token.line,
                    x: cursor,
                    start: token.start,
                    kashida: kashida[tokenIndex],
                    extraWidth: extra
                )
            )
            cursor -= space
        }
        return words
    }

    /// The tatweel glyph and its advance in this face.
    fileprivate static func tatweelMetrics(of font: UIFont) -> (CGGlyph, CGFloat) {
        let ctFont = font as CTFont
        var character: UniChar = 0x0640
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(ctFont, &character, &glyph, 1) else {
            return (0, 0)
        }
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &glyph, &advance, 1)
        return (glyph, advance.width)
    }

    private static func isDigit(_ character: unichar) -> Bool {
        (0x0660...0x0669).contains(character)
            || (0x0030...0x0039).contains(character)
    }

    private static func isMark(_ character: unichar) -> Bool {
        (0x064B...0x065F).contains(character)
            || character == 0x0670
            || (0x06D6...0x06ED).contains(character)
    }

    private static func joinsLeft(_ character: unichar) -> Bool {
        let nonJoiners: [unichar] = [
            0x0621, 0x0624, 0x0626, 0x0627, 0x0629, 0x062F, 0x0630,
            0x0632, 0x0633, 0x0648, 0x0649,
        ]
        return (0x0600...0x06FF).contains(character)
            && !isMark(character)
            && !nonJoiners.contains(character)
    }

    /// `boundary` is a UTF-16 index in the whole paragraph. A kashida is
    /// safe only between two joining letters.
    private static func kashidaIsSafe(
        in text: NSString, boundary: Int, wordStartsWithDigit: Bool
    ) -> Bool {
        guard !wordStartsWithDigit, boundary > 0, boundary < text.length else {
            return false
        }
        var previous: unichar?
        var cursor = boundary - 1
        while cursor >= 0 {
            let character = text.character(at: cursor)
            if !isMark(character) { previous = character; break }
            cursor -= 1
        }
        var next: unichar?
        cursor = boundary
        while cursor < text.length {
            let character = text.character(at: cursor)
            if !isMark(character) { next = character; break }
            cursor += 1
        }
        guard let previous, let next else { return false }
        if previous == 0x0644, next == 0x0627 { return false }
        return joinsLeft(previous) && joinsLeft(next)
    }

    private static func isWordSeparator(_ character: unichar) -> Bool {
        character == 0x20 || character == 0x00A0
    }

    /// One space in the mushaf face, measured from the face itself.
    private static func spaceAdvance(of font: UIFont) -> CGFloat {
        let ctFont = font as CTFont
        var character: UniChar = 0x20
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(ctFont, &character, &glyph, 1) else {
            return CGFloat(font.pointSize) * 0.25
        }
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &glyph, &advance, 1)
        return advance.width
    }

    /// The paragraph: every ayah of the surah, its rosette, and the space
    /// between them, with the font and line spacing baked in.
    ///
    /// Every character carries one font and one paragraph style. Colour is not
    /// an attribute at all: it is stored separately, one entry per UTF-16
    /// unit, and the drawing view paints each glyph with its own ink. Colouring
    /// by attribute would split the line into CoreText runs, and a run boundary
    /// inside a word breaks the cursive joins and the mark attachment.
    private static func attributed(
        _ verses: [[TajweedSegment]],
        textSize: Double,
        showsTajweed: Bool,
        showsAyahNumbers: Bool,
        alignment: NSTextAlignment
    ) -> MushafInk? {
        // No `?? systemFont`: if the bundled face did not register, the right
        // outcome is an empty reader that says so, not the Quran set in a
        // system face whose marks and joins are not the Mushaf's.
        guard let font = Theme.mushafFont(size: textSize) else { return nil }
        let ink = Theme.uiTextPrimary
        let markerInk = Theme.uiMushafOrnament

        let characters = NSMutableString()
        var colors: [UIColor] = []
        var verseStarts: [Int] = []

        func append(_ string: String, _ color: UIColor) {
            // Four code points this edition uses are outside the bundled
            // face's orthography. The page presents them with the marks the
            // same publisher's plain edition uses for the same signs, so the
            // face draws real marks instead of its placeholder outline. The
            // colour is repeated once per UTF-16 unit of the rewritten string,
            // which keeps one ink per unit.
            let presented = MushafOrthography.presentingSupportedMarks(string)
            characters.append(presented)
            colors.append(contentsOf: repeatElement(color, count: presented.utf16.count))
        }

        for (index, verse) in verses.enumerated() {
            if index > 0 {
                append(" ", ink)
            }
            verseStarts.append(characters.length)
            for segment in verse {
                let color = showsTajweed
                    ? segment.rule?.group.map(Theme.uiTajweed) ?? ink
                    : ink
                append(segment.text, color)
            }
            if showsAyahNumbers {
                // The number alone: in KFGQPC HAFS an Arabic-Indic digit *is*
                // the ornate rosette, so the old explicit ۝ drew a second,
                // empty one. A non-breaking space keeps the rosette on the last
                // word's line. Text and number share one font: the rosette is
                // composed by the face's own GSUB, not by a second face.
                let number = ArabicNumerals.string(index + 1)
                append("\u{00A0}" + number, markerInk)
            }
        }

        let out = NSMutableAttributedString(string: characters as String)
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.baseWritingDirection = .rightToLeft
        style.lineBreakMode = .byWordWrapping
        style.lineSpacing = Theme.mushafLineSpacing(textSize)
        let whole = NSRange(location: 0, length: out.length)
        out.addAttributes(
            [.font: font, .paragraphStyle: style],
            range: whole
        )

        // Direction, stated to CoreText twice.
        //
        // `NSParagraphStyle` is a UIKit object; the framesetter reads neither
        // its alignment nor its `baseWritingDirection`, so a paragraph left
        // with only that attribute is laid out at the default base level and
        // every line runs from the left margin with the words in string order.
        // These two are the ones CoreText actually honours:
        //
        //  * `kCTParagraphStyleAttributeName` — the framesetter's own base
        //    writing direction, which decides the level of the paragraph and
        //    therefore which edge a line hangs from.
        //  * `kCTWritingDirectionAttributeName` — an explicit right-to-left
        //    embedding over the whole paragraph, the attribute form of an
        //    RLE…PDF pair. It fixes the level of the text itself, so the words
        //    resolve right to left even if the paragraph style is ever lost.
        //
        // Both are layout instructions. Neither adds a character, a glyph, or
        // a run boundary, and neither can change a single Quranic letter.
        out.addAttribute(
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String),
            value: coreTextParagraphStyle(alignment: alignment),
            range: whole
        )
        out.addAttribute(
            NSAttributedString.Key(kCTWritingDirectionAttributeName as String),
            value: [NSNumber(value: CTWritingDirection.rightToLeft.rawValue)],
            range: whole
        )

        // Two invariants the drawing path cannot survive without, checked once
        // per surah: exactly one ink per UTF-16 unit, and neither respelled
        // mark reaching the shaper. The Linux tests never build this target, so
        // without these a deleted alias call would ship a missing glyph and a
        // desynced ink array would paint every page from the wrong offset.
        assert(colors.count == out.length, "ink array desynced from the paragraph")
        let presented = out.string.unicodeScalars
        assert(
            !presented.contains("\u{0672}"),
            "U+0672 reached CoreText; the text face has no glyph for it"
        )
        assert(
            !presented.contains("\u{06DF}"),
            "U+06DF reached CoreText; the text face has no glyph for it"
        )
        assert(
            !presented.contains("\u{06E3}"),
            "U+06E3 reached CoreText; the text face has no glyph for it"
        )
        assert(
            !presented.contains("\u{06EB}"),
            "U+06EB reached CoreText; the text face has no glyph for it"
        )
        return MushafInk(
            text: out,
            colors: colors,
            font: font,
            verseStarts: verseStarts
        )
    }

    /// The paragraph style CoreText itself reads.
    ///
    /// `NSParagraphStyle` is a UIKit object. The framesetter does not read its
    /// `baseWritingDirection`, so a paragraph carrying only that attribute is
    /// laid out at the default base level: every line starts at the left margin
    /// and the words follow the string from left to right. This is the
    /// attribute CoreText does read.
    ///
    /// Only direction and alignment are set. Spacing is deliberately left at
    /// CoreText's defaults so that adding direction cannot change how tall a
    /// page is.
    private static func coreTextParagraphStyle(
        alignment: NSTextAlignment
    ) -> CTParagraphStyle {
        var direction = CTWritingDirection.rightToLeft
        var textAlignment: CTTextAlignment
        switch alignment {
        case .left: textAlignment = .left
        case .center: textAlignment = .center
        case .right: textAlignment = .right
        case .justified: textAlignment = .justified
        default: textAlignment = .natural
        }
        return withUnsafePointer(to: &direction) { directionPointer in
            withUnsafePointer(to: &textAlignment) { alignmentPointer in
                let settings = [
                    CTParagraphStyleSetting(
                        spec: .baseWritingDirection,
                        valueSize: MemoryLayout<CTWritingDirection>.size,
                        value: directionPointer
                    ),
                    CTParagraphStyleSetting(
                        spec: .alignment,
                        valueSize: MemoryLayout<CTTextAlignment>.size,
                        value: alignmentPointer
                    )
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
    }

    /// True when every visible character in `string` has a glyph in `font`.    ///
    /// This is the last line of defence against a missing Quranic mark: the
    /// bundled text is checked against the bundled face, and a font that has
    /// lost a glyph refuses the page instead of drawing a `.notdef` box or
    /// letting CoreText borrow the character from another family. Whitespace
    /// and format controls (ZWNJ, ZWJ) are allowed to be absent from the cmap;
    /// they are layout instructions, not Quranic glyphs.
    private static func canRender(_ string: String, font: UIFont) -> Bool {
        let ctFont = font as CTFont
        for scalar in Set(string.unicodeScalars) {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            switch scalar.properties.generalCategory {
            case .format, .control:
                continue
            default:
                break
            }
            let units = Array(String(scalar).utf16)
            var characters = units
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            guard CTFontGetGlyphsForCharacters(
                ctFont,
                &characters,
                &glyphs,
                units.count
            ) else { return false }
        }
        return true
    }
}

/// A laid-out paragraph together with the ink of every UTF-16 unit in it.
private struct MushafInk {
    let text: NSAttributedString
    let colors: [UIColor]
    let font: UIFont
    /// UTF-16 location of each verse's first character, for mapping a laid
    /// out line back to its ayah — and from there to its canonical page.
    let verseStarts: [Int]
}

// MARK: - Drawing

/// Draws one slice of the surah. A real line drawing, not a text view: the
/// lines are already positioned by the surah's layout, so the slice cannot
/// re-wrap, clip, or centre them differently from their neighbours.
struct MushafTextSliceView: UIViewRepresentable {
    let slice: MushafTextSlice

    func makeUIView(context: Context) -> MushafTextSliceUIView {
        MushafTextSliceUIView(slice: slice)
    }

    func updateUIView(_ uiView: MushafTextSliceUIView, context: Context) {
        uiView.slice = slice
    }

    /// The page is exactly as tall as the lines it holds. Reporting the height
    /// here — instead of letting a text view measure itself — is what stops
    /// the lazy stack from guessing.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: MushafTextSliceUIView,
        context: Context
    ) -> CGSize? {
        CGSize(width: proposal.width ?? uiView.bounds.width, height: slice.height)
    }
}

final class MushafTextSliceUIView: UIView {
    var slice: MushafTextSlice? {
        didSet {
            guard slice !== oldValue else { return }
            accessibilityLabel = slice?.plainText
            setNeedsDisplay()
        }
    }

    init(slice: MushafTextSlice?) {
        self.slice = slice
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = slice?.plainText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MushafTextSliceUIView is never decoded from a nib")
    }

    override func draw(_ rect: CGRect) {
        guard let slice, !slice.lines.isEmpty,
              let context = UIGraphicsGetCurrentContext()
        else { return }

        context.saveGState()
        // CoreText draws upwards from the bottom; UIKit views draw downwards
        // from the top. Flip once, then every baseline is "height - y".
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)

        for line in slice.lines {
            for word in line.words {
                context.saveGState()
                context.translateBy(x: word.x, y: bounds.height - line.baseline)
                Self.draw(
                    word.line,
                    colors: slice.colors,
                    // A word's line numbers its glyphs from zero, so its ink
                    // is found by adding the word's place in the paragraph.
                    colorBase: slice.colorBase - word.start,
                    kashida: word.kashida,
                    in: context
                )
                context.restoreGState()
            }
        }
        context.restoreGState()
    }

    /// Draws a shaped line glyph by glyph, batching neighbours that share ink.
    ///
    /// The glyphs and their positions come from a single `CTLine`; nothing is
    /// laid out again per colour. That is what keeps the cursive joins, the
    /// Allah ligature, and the mark attachment CoreText chose for the line
    /// exactly as they were shaped. Colouring by attributed run would have
    /// split the line into separately shaped pieces, which is what put the
    /// tashkeel beside its letters and drew the madd alifs as dotted circles.
    ///
    /// Drawing one glyph per `CTFontDrawGlyphs` call was correct but wasteful:
    /// a page is several hundred calls, each re-entering the font machinery.
    /// Consecutive glyphs of the same ink now go out in one call, which for
    /// plain text is a single call per line and for tajweed is one per colour
    /// change. Positions are passed through unchanged, so the batch is the
    /// same drawing, just fewer entries into CoreText.
    private static func draw(
        _ line: CTLine,
        colors: [UIColor],
        colorBase: Int,
        kashida: [Int],
        in context: CGContext
    ) {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return }

        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }

            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName] else { continue }
            let font = value as! CTFont

            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            let range = CFRange(location: 0, length: count)
            CTRunGetGlyphs(run, range, &glyphs)
            CTRunGetPositions(run, range, &positions)
            CTRunGetStringIndices(run, range, &indices)

            // Insert tatweel glyphs into the glyph stream at paint time. The
            // attributed string is untouched, so every join and mark stays
            // exactly where CoreText shaped it.
            var drawnGlyphs: [CGGlyph] = []
            var drawnPositions: [CGPoint] = []
            var drawnIndices: [CFIndex] = []
            let (tatweel, advance) = MushafTextLayout.tatweelMetrics(
                of: Theme.mushafFont(size: 26) ?? UIFont.systemFont(ofSize: 26)
            )
            var shift: CGFloat = 0
            for glyphIndex in 0..<count {
                drawnGlyphs.append(glyphs[glyphIndex])
                drawnPositions.append(
                    CGPoint(
                        x: positions[glyphIndex].x + shift,
                        y: positions[glyphIndex].y
                    )
                )
                drawnIndices.append(indices[glyphIndex])
                let additions = glyphIndex < kashida.count
                    ? max(0, kashida[glyphIndex]) : 0
                if tatweel != 0, advance > 0 {
                    for step in 1...additions {
                        drawnGlyphs.append(tatweel)
                        drawnPositions.append(
                            CGPoint(
                                x: positions[glyphIndex].x + shift
                                    + CGFloat(step) * advance,
                                y: positions[glyphIndex].y
                            )
                        )
                        drawnIndices.append(indices[glyphIndex])
                    }
                    shift += CGFloat(additions) * advance
                }
            }

            var batchGlyphs: [CGGlyph] = []
            var batchPositions: [CGPoint] = []
            batchGlyphs.reserveCapacity(count)
            batchPositions.reserveCapacity(count)
            var batchInk: UIColor?

            func flush() {
                guard let ink = batchInk, !batchGlyphs.isEmpty else { return }
                let batchCount = batchGlyphs.count
                Theme.setInk(ink, in: context)
                batchGlyphs.withUnsafeBufferPointer { glyphBuffer in
                    batchPositions.withUnsafeBufferPointer { positionBuffer in
                        guard let glyphAddress = glyphBuffer.baseAddress,
                              let positionAddress = positionBuffer.baseAddress
                        else { return }
                        CTFontDrawGlyphs(
                            font,
                            glyphAddress,
                            positionAddress,
                            batchCount,
                            context
                        )
                    }
                }
                batchGlyphs.removeAll(keepingCapacity: true)
                batchPositions.removeAll(keepingCapacity: true)
            }

            for index in drawnGlyphs.indices {
                // String indices are paragraph-relative; this page's ink
                // starts at `colorBase`. Inserted kashida inherits the ink
                // of the glyph it follows.
                let character = Int(drawnIndices[index]) - colorBase
                let color = colors.indices.contains(character)
                    ? colors[character]
                    : Theme.uiTextPrimary
                if batchInk != color {
                    flush()
                    batchInk = color
                }
                batchGlyphs.append(drawnGlyphs[index])
                batchPositions.append(drawnPositions[index])
            }
            flush()
        }
    }
}
