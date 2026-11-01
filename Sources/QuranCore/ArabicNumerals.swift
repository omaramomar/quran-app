import Foundation

/// Arabic-Indic digits for a mushaf page, where an ayah closes with ۝١٢٣
/// rather than with a Latin numeral.
public enum ArabicNumerals {
    private static let digits: [Character] = ["٠", "١", "٢", "٣", "٤", "٥", "٦", "٧", "٨", "٩"]

    /// `0` → `٠`, `114` → `١١٤`. Negative input renders its absolute value:
    /// an ayah number is never negative, and a stray minus sign would be a
    /// worse answer than a readable number.
    public static func string(_ number: Int) -> String {
        let value = abs(number)
        if value == 0 { return String(digits[0]) }
        var out = ""
        var remaining = value
        while remaining > 0 {
            out = String(digits[remaining % 10]) + out
            remaining /= 10
        }
        return out
    }
}
