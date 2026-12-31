// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// A loan that is paid back with the same amount each time. It becomes three formulas.
public struct LoanModel: Equatable, Sendable {
    /// As typed: what is owed now, the interest for a year in percent, and how many payments are left.
    public var owed = ""
    public var percent = ""
    public var payments = ""
    /// How often it is paid in a year.
    public let perYear: Int

    public init(perYear: Int) { self.perYear = perYear }

    private var start: String? {
        guard value(owed) != nil, value(percent) != nil, count != nil else { return nil }
        return "\(Self.tidy(percent)) / \(100 * perYear)"
    }

    public var count: Int? { Int(Self.tidy(payments)).flatMap { (1...2000).contains($0) ? $0 : nil } }

    private var end: String { "\(count ?? 0) : \(Self.tidy(owed)) : 0 : 0" }

    /// What is paid, and the parts of it that pay back and that are interest.
    public var formulas: (whole: String, back: String, interest: String)? {
        start.map { rate in
            func part(_ name: String) -> String { name + "( " + [rate, "i", end].joined(separator: " : ") + " )" }
            return ("pmt( " + [rate, end].joined(separator: " : ") + " )", part("ppmt"), part("ipmt"))
        }
    }

    public struct Payment: Equatable, Identifiable, Sendable {
        public let id: Int
        public let interest: String
        public let back: String
        /// What is still owed after it.
        public let left: String
    }

    /// Every payment until nothing is owed. The last one takes what rounding has left, so the end is always zero.
    public func plan(currency: String) -> [Payment] {
        guard let formulas, let count, let start = LocalBook.cents(of: Self.tidy(owed)) else { return [] }
        let coins = Money.coins(of: currency)
        func money(_ formula: String, _ number: Int) -> Money? { LocalBook.cents(of: formula.replacing(": i :", with: ": \(number) :")).flatMap { try? $0.roundedHalfUp(toFraction: coins) } }
        func text(_ money: Money) -> String { (try? money.written()).flatMap { Amount($0) }.map { AmountText.text($0, currency: currency) } ?? "" }
        var left = start, rows: [Payment] = []
        for number in 1...count {
            guard let interest = money(formulas.interest, number), var back = money(formulas.back, number) else { return [] }
            if number == count { back = left }
            guard let rest = try? Money.subtract(left, back) else { return [] }
            left = rest
            rows.append(Payment(id: number, interest: text(interest), back: text(back), left: text(left)))
        }
        return rows
    }

    /// "$1,580.17", to see whether it is the one from the contract.
    public func payment(currency: String) -> String? {
        guard let formulas, let money = LocalBook.cents(of: formulas.whole), let text = try? money.roundedHalfUp(toFraction: Money.coins(of: currency)).written(), let amount = Amount(text) else { return nil }
        return AmountText.text(amount, currency: currency)
    }

    /// Positive, and a number by itself.
    private func value(_ text: String) -> Money? {
        let text = Self.tidy(text)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }), let money = LocalBook.cents(of: "\(text) * 1000"), money.num > 0 else { return nil }
        return money
    }

    private static func tidy(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces) }
}
