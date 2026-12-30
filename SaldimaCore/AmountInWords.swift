// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// "One Thousand Two Hundred Thirty Four and 56/100", as it stands on a check.
public enum AmountInWords {
    /// In English exactly as GnuCash writes it. Other languages are spelled as the phone does it. The sign is left out.
    public static func text(_ money: Money, coins: Int64 = 100, language: String = "en") -> String {
        let parts = max(coins, 1), exact = (try? money.roundedHalfUp(toFraction: parts)) ?? money
        let num = exact.num.magnitude, denom = UInt64(max(exact.denom, 1)), units = num / denom
        let rest = denom == UInt64(parts) ? num % denom : (num % denom) * UInt64(parts) / denom
        let whole = language.hasPrefix("en") ? english(units) : spelled(units, language)
        guard parts > 1 else { return whole }
        let digits = String(parts).count - 1, small = String(rest)
        let fraction = String(repeating: "0", count: max(0, digits - small.count)) + small + "/" + String(parts)
        return language.hasPrefix("en") ? "\(whole) and \(fraction)" : "\(whole) \(fraction)"
    }

    private static let small = [
        "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve", "Thirteen", "Fourteen", "Fifteen", "Sixteen", "Seventeen",
        "Eighteen", "Nineteen",
    ]
    private static let tens = ["", "", "Twenty", "Thirty", "Forty", "Fifty", "Sixty", "Seventy", "Eighty", "Ninety"]
    private static let large = ["", " Thousand", " Million", " Billion", " Trillion", " Quadrillion", " Quintillion"]

    private static func english(_ number: UInt64) -> String {
        guard number > 0 else { return small[0] }
        var left = number, words: [String] = []
        for name in large where left > 0 {
            let group = Int(left % 1000)
            left /= 1000
            if group > 0 { words.insert(hundreds(group) + name, at: 0) }
        }
        return words.joined(separator: " ")
    }

    private static func hundreds(_ number: Int) -> String {
        var words: [String] = []
        if number >= 100 { words.append(small[number / 100] + " Hundred") }
        let rest = number % 100
        if rest >= 20 {
            words.append(tens[rest / 10])
            if rest % 10 > 0 { words.append(small[rest % 10]) }
        } else if rest > 0 {
            words.append(small[rest])
        }
        return words.joined(separator: " ")
    }

    private static func spelled(_ number: UInt64, _ language: String) -> String {
        let format = NumberFormatter()
        (format.numberStyle, format.locale) = (.spellOut, Locale(identifier: language))
        let text = format.string(from: NSNumber(value: number)) ?? String(number)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
