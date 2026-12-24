// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore
import SaldimaClient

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
        _ amount: Amount, currency: String, negated: Bool = false, sign: Sign = .negativeOnly
    ) -> String {
        let parts = split(amount)
        let mark: String = switch (sign, direction(amount, negated: negated)) {
        case (.none, _), (_, .zero), (.negativeOnly, .positive): ""
        case (_, .negative): "\u{2212}"
        case (.both, .positive): "+"
        }
        return mark + Money.currencyPrefix(for: currency) + grouped(parts.whole) + parts.decimals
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

    private static func grouped(_ digits: Substring) -> String {
        var result = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index).isMultiple(of: 3) { result.append(",") }
            result.append(digit)
        }
        return result
    }
}
