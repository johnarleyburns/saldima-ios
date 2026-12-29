// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Writes an amount for people. It works on the server's own digits, so nothing
/// is ever rounded.
public enum AmountText {
    public enum Sign: Sendable {
        /// Marks what is below zero.
        case negativeOnly
        /// Marks both ways, for a change rather than a balance.
        case both
        /// For when words beside it say which way it goes.
        case none
    }

    public static func text(
        _ amount: Amount, currency: String, negated: Bool = false, sign: Sign = .negativeOnly, habits: NumberHabits = .current
    ) -> String {
        let parts = split(amount)
        let mark: String = switch (sign, direction(amount, negated: negated)) {
        case (.none, _), (_, .zero), (.negativeOnly, .positive): ""
        case (_, .negative): "\u{2212}"
        case (.both, .positive): "+"
        }
        // A yen has no parts. Should there be some all the same, they are not hidden.
        let isWhole = Money.hasNoCents(currency) && parts.decimals.allSatisfy { $0 == "." || $0 == "0" }
        // A dinar has a thousand parts, and all three places are written.
        let decimals = parts.decimals + (parts.decimals.count == 3 && Money.coins(of: currency) == 1_000 ? "0" : "")
        let number = habits.grouped(parts.whole) + (isWhole ? "" : decimals.replacing(".", with: habits.decimal))
        let symbol = Money.currencyPrefix(for: currency)
        // Between words that run from right to left, an amount still runs from left to right.
        let start = habits.isRightToLeft ? "\u{200E}" : ""
        return start + mark + (habits.isSymbolLast ? number + "\u{A0}" + symbol.filter { !$0.isWhitespace } : symbol + number)
    }

    /// Stands in an empty field.
    public static let zero = typed("0.00")
    public static func zero(in currency: String) -> String { Mils.typed(0, in: currency) }

    /// What somebody typed, or nil when it is no amount.
    @MainActor public static func read(_ text: String, in currency: String) -> Amount? { NewReceiptModel.amount(from: text, in: currency) }

    /// "12.50" as this person would type it.
    public static func typed(_ digits: String, habits: NumberHabits = .current) -> String { digits.replacing(".", with: habits.decimal) }

    /// The other way round: "1.234,50" from Germany is "1234.50".
    static func plain(_ text: String, habits: NumberHabits = .current) -> String {
        guard habits.decimal == ",", let last = text.lastIndex(where: { $0 == "." || $0 == "," }) else { return text }
        guard text.contains(","), text.contains(".") else {
            if text[last] == "," { return text.replacing(",", with: ".") }
            // "1.234" is a thousand there, and "12.50" can only be a price.
            let hasThree = text[last...].dropFirst().prefix(while: \.isNumber).count == 3
            return hasThree ? text.replacing(".", with: "") : text
        }
        let part = text[text.index(after: last)...]
        return text[..<last].filter { $0 != "." && $0 != "," } + "." + part
    }

    /// For VoiceOver, which reads no signs.
    public static func spoken(_ amount: String) -> String {
        let plain = amount.drop { $0 == "\u{200E}" }
        return switch plain.first {
        case "\u{2212}": say("minus \(plain.dropFirst())")
        case "+": say("plus \(plain.dropFirst())")
        default: String(plain)
        }
    }

    public enum Direction: Sendable {
        case negative, zero, positive
    }

    public static func direction(_ amount: Amount, negated: Bool = false) -> Direction {
        if !amount.rawValue.contains(where: { ("1"..."9").contains($0) }) { return .zero }
        return amount.rawValue.hasPrefix("-") != negated ? .negative : .positive
    }

    private static func split(_ amount: Amount) -> (whole: Substring, decimals: Substring) {
        let digits = amount.rawValue.drop { $0 == "-" }
        let point = digits.firstIndex(of: ".") ?? digits.endIndex
        return (digits[..<point], digits[point...])
    }
}

/// How numbers are written where this person lives.
public struct NumberHabits: Equatable, Sendable {
    public let decimal: String
    public let thousands: String
    /// 1,23,45,678 in India: three digits, and then always two.
    public let isIndian: Bool
    /// "5,00 \u{20AC}"
    public let isSymbolLast: Bool
    public let isRightToLeft: Bool

    public static let current = NumberHabits(.autoupdatingCurrent)

    public init(_ locale: Locale) {
        let money = NumberFormatter()
        money.locale = locale
        money.numberStyle = .currency
        let marks: Set = [".", ","]
        // Where people write other digits, these are not theirs either.
        let isPlain = marks.contains(locale.decimalSeparator ?? "")
        decimal = isPlain ? locale.decimalSeparator ?? "." : "."
        let found = locale.groupingSeparator ?? ""
        thousands = !isPlain || found.isEmpty || found == decimal ? (decimal == "." ? "," : ".") : found
        isIndian = 1_234_567.formatted(IntegerFormatStyle<Int>(locale: locale)).prefix(while: \.isNumber).count == 2
        isSymbolLast = isPlain && (money.positiveFormat ?? "").trimmingCharacters(in: .controlCharacters).hasSuffix("\u{A4}")
        isRightToLeft = locale.language.characterDirection == .rightToLeft
    }

    func grouped(_ digits: Substring) -> String {
        var result = ""
        for (index, digit) in digits.enumerated() {
            let left = digits.count - index
            if index > 0, left == 3 || (left > 3 && (left - 3).isMultiple(of: isIndian ? 2 : 3)) { result += thousands }
            result.append(digit)
        }
        return result
    }
}
