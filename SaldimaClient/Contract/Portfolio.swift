// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Starts as GnuCash starts, which decides for itself what the price of today is.
public struct PortfolioChoices: Codable, Equatable, Sendable {
    /// Which shares are sold first, and so what they had cost.
    public enum Basis: String, Codable, CaseIterable, Identifiable, Sendable {
        case average, firstIn, lastIn
        public var id: Self { self }
    }

    public enum Fees: String, Codable, CaseIterable, Identifiable, Sendable {
        case inBasis, inGain, leftOut
        public var id: Self { self }
    }

    /// Nil for all of them.
    public var accounts: Set<Guid>?
    public var basis = Basis.average
    public var fees = Fees.inBasis
    public var prices = ReportChoices.Prices.nearest
    /// The prices in the book come before what was paid last.
    public var prefersList = true
    public var showsEmpty = false

    public init() {}
}

/// Shares and funds on one day.
public struct RunPortfolio: ToolCall, Equatable {
    public static let name = "run_portfolio"

    public let day: Day
    public let choices: PortfolioChoices

    public init(day: Day, choices: PortfolioChoices = .init()) { (self.day, self.choices) = (day, choices) }

    public struct Sums: Codable, Equatable, Sendable {
        public let basis: Amount, value: Amount, moneyIn: Amount, moneyOut: Amount, realized: Amount, unrealized: Amount, gain: Amount
        public let income: Amount, fees: Amount, back: Amount
        /// Hundredths of a percent of the money that was put in. Nil without any.
        public let rateOfGain: Int?, rateOfReturn: Int?

        public init(
            basis: Amount, value: Amount, moneyIn: Amount, moneyOut: Amount, realized: Amount, unrealized: Amount, gain: Amount, income: Amount, fees: Amount, back: Amount,
            rateOfGain: Int?, rateOfReturn: Int?
        ) {
            (self.basis, self.value, self.moneyIn, self.moneyOut, self.realized, self.unrealized) = (basis, value, moneyIn, moneyOut, realized, unrealized)
            (self.gain, self.income, self.fees, self.back, self.rateOfGain, self.rateOfReturn) = (gain, income, fees, back, rateOfGain, rateOfReturn)
        }
    }

    public struct Row: Codable, Equatable, Sendable {
        public let account: Guid
        public let name: String
        public let code: String
        /// "17.5"
        public let shares: String
        /// Nil when nothing says it.
        public let price: String?
        /// Of the price.
        public let currency: String
        public let sums: Sums

        public init(account: Guid, name: String, code: String, shares: String, price: String?, currency: String, sums: Sums) {
            (self.account, self.name, self.code, self.shares, self.price, self.currency, self.sums) = (account, name, code, shares, price, currency, sums)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let rows: [Row]
        public let total: Sums
        public let complete: Bool

        public init(currency: String, rows: [Row], total: Sums, complete: Bool) {
            (self.currency, self.rows, self.total, self.complete) = (currency, rows, total, complete)
        }
    }
}
