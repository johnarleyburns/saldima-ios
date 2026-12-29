// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Amounts as whole numbers of thousandths, so that a form can add and compare them. No currency has smaller parts.
enum Mils {
    static func of(_ amount: Amount) -> Int64? {
        guard let money = try? Money.parseHalfUp(amount.rawValue, fraction: 1_000) else { return nil }
        let (count, overflow) = money.num.multipliedReportingOverflow(by: 1_000 / money.denom)
        return overflow ? nil : count
    }

    /// "31.08", "-5" or "1,234.50". Nil for anything else, and for nothing.
    @MainActor static func read(_ text: String, in currency: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let isMinus = trimmed.hasPrefix("-") || trimmed.hasPrefix("\u{2212}")
        let digits = isMinus ? String(trimmed.dropFirst()) : trimmed
        if digits.contains("0"), digits.allSatisfy({ "0.,".contains($0) }) { return 0 }
        return NewReceiptModel.amount(from: digits, in: currency).flatMap(of).map { isMinus ? -$0 : $0 }
    }

    static func text(_ count: Int64) -> String { (try? Money(num: count, denom: 1_000).written()) ?? "0.00" }
    static func amount(_ count: Int64) -> Amount? { Amount(text(count)) }

    /// How many of them the smallest coin has.
    static func coin(of currency: String) -> Int64 { 1_000 / Money.coins(of: currency) }

    /// As this person would type it: "12.50", "1250" yen, "12.500" dinars.
    static func typed(_ count: Int64, in currency: String) -> String {
        let coins = Money.coins(of: currency)
        guard coins != 100, count % coin(of: currency) == 0, let text = try? Money(num: count, denom: 1_000).formatted(fraction: coins) else { return AmountText.typed(text(count)) }
        return AmountText.typed(text)
    }
}
