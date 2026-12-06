import Foundation

/// Cuts a laid-out surah into page-sized slices without touching the text.
///
/// The reader lays a whole surah out once and then draws it as several views.
/// Slicing at line boundaries is what keeps the flow continuous: a page starts
/// where one of the paragraph's own lines starts, so the page that follows
/// re-wraps its text exactly as the paragraph would have, and no line is split,
/// repeated, or doubled in height.
///
/// The maths lives here, away from CoreText, so it can be tested on Linux.
public enum MushafPagination {

    /// Page ranges for a laid-out paragraph.
    ///
    /// - Parameters:
    ///   - lineTops: the top of each line's box, in reading order, measured
    ///     from the top of the text and normalised so the first line is at `0`.
    ///   - totalHeight: the height of the whole paragraph, which may be a
    ///     little more than the last line's top (descender and leading).
    ///   - maxHeight: the tallest page a reader wants. A single line taller
    ///     than this still gets a page of its own: a line is never split.
    ///
    /// The ranges cover every line exactly once and are non-empty.
    public static func pages(
        lineTops: [Double],
        totalHeight: Double,
        maxHeight: Double
    ) -> [Range<Int>] {
        guard !lineTops.isEmpty, maxHeight > 0 else { return [] }

        // A page from line `start` to line `end` is `end - start` lines tall and
        // ends at the next line's top. The last page ends at the paragraph's
        // bottom, which holds the final descender.
        let bottom = max(totalHeight, lineTops[lineTops.count - 1] + 1)

        func pageHeight(_ start: Int, _ end: Int) -> Double {
            (end < lineTops.count ? lineTops[end] : bottom) - lineTops[start]
        }

        var pages: [Range<Int>] = []
        pages.reserveCapacity(lineTops.count / 4 + 1)
        var start = 0
        while start < lineTops.count {
            // Always at least one line: a page that holds nothing cannot be
            // scrolled past.
            var end = start + 1
            while end < lineTops.count, pageHeight(start, end + 1) <= maxHeight {
                end += 1
            }
            pages.append(start..<end)
            start = end
        }
        return pages
    }
}
