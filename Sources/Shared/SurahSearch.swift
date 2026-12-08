import Foundation

/// Matching for "go to surah" search. Numbers are the canonical mushaf
/// order (1 = Al-Fatihah), never an index into a sorted display array.
public enum SurahSearch {
    public static func matches(_ surah: Surah, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !needle.isEmpty else { return true }
        if surah.nameSimple.lowercased().contains(needle) { return true }
        if surah.nameArabic.contains(needle) { return true }
        let number = String(surah.id)
        return number == needle || number.hasPrefix(needle)
    }
}
