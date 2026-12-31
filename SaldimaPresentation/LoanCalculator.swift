// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Works out one number of a loan from the others. Nothing of it goes into the book.
public struct LoanCalculator: Equatable, Sendable {
    public enum Field: CaseIterable, Identifiable, Sendable {
        case payment, times, rate, owed, left

        public var id: Self { self }

        public var title: String {
            switch self {
            case .payment: say("Each payment")
            case .times: say("Number of payments")
            case .rate: say("Interest a year, in percent")
            case .owed: say("Owed at first")
            case .left: say("Still owed at the end")
            }
        }
    }

    /// How often something happens in a year.
    public static let frequencies = [1, 2, 3, 4, 6, 12, 24, 26, 52, 360, 365]

    public static func title(ofFrequency times: Int?) -> String {
        switch times {
        case 1: say("Once a year")
        case 2: say("Twice a year")
        case 3: say("Three times a year")
        case 4: say("Every quarter")
        case 6: say("Every two months")
        case 12: say("Every month")
        case 24: say("Twice a month")
        case 26: say("Every two weeks")
        case 52: say("Every week")
        case 360: say("Every day, 360 in a year")
        case 365: say("Every day, 365 in a year")
        default: say("All the time")
        }
    }

    public var wanted = Field.payment
    public var paymentsAYear = 12
    /// Nil for all the time.
    public var compounding: Int? = 12
    public var isPaidAtStart = false
    /// As typed.
    private var typed: [Field: String] = [.left: "0"]
    public let currency: String

    public init(currency: String) { self.currency = currency }

    public subscript(_ field: Field) -> String {
        get { typed[field] ?? "" }
        set { typed[field] = newValue }
    }

    private func number(_ field: Field) -> Double? {
        let text = AmountText.plain(self[field].trimmingCharacters(in: .whitespaces))
        guard !text.isEmpty, let money = InvoiceNumber.money(text) else { return nil }
        let value = Double(money.num) / Double(money.denom)
        return switch field {
        case .times: value > 0 && value <= 100_000 ? value : nil
        case .rate: value >= 0 && value <= 1000 ? value : nil
        case .payment, .owed, .left: value
        }
    }

    private var solved: (loan: LoanMath, value: Double)? {
        var loan = LoanMath(paymentsAYear: paymentsAYear, compounding: compounding, isPaidAtStart: isPaidAtStart)
        for field in Field.allCases where field != wanted {
            guard let value = number(field) else { return nil }
            switch field {
            case .payment: loan.payment = value
            case .times: loan.times = value
            case .rate: loan.rate = value
            case .owed: loan.owed = value
            case .left: loan.left = value
            }
        }
        let value: Double?
        switch wanted {
        case .payment:
            value = loan.solvedPayment
            loan.payment = Self.cents(value ?? 0)
        case .times:
            value = loan.solvedTimes
            loan.times = (value ?? 0).rounded()
        case .rate: value = loan.solvedRate
        case .owed: value = loan.solvedOwed
        case .left: value = loan.solvedLeft
        }
        return value.map { (loan, $0) }
    }

    private static func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    private func text(_ value: Double) -> String { Amount(String(format: "%.2f", value)).map { AmountText.text($0, currency: currency) } ?? "" }

    /// The number that was asked for. Nil until the others are there, or when no loan is like that.
    public var answer: String? {
        guard let solved else { return nil }
        return switch wanted {
        // One that is not whole needs one more, smaller payment.
        case .times: solved.value.rounded().formatted(.number.precision(.fractionLength(0)))
        case .rate: AmountText.typed(String(format: "%.5f", solved.value))
        case .payment, .owed, .left: text(solved.value)
        }
    }

    /// All others are typed, and still nothing fits.
    public var isImpossible: Bool { Field.allCases.allSatisfy { $0 == wanted || number($0) != nil } && solved == nil }

    /// All payments together.
    public var paid: String? { solved.map { text($0.loan.payment * $0.loan.times) } }
}
