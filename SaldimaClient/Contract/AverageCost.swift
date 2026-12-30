// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// All that happened to one kind of shares, each time with what all of them have cost by then.
public struct RunAverageCost: ToolCall, Equatable {
    public static let name = "run_average_cost"

    /// Nil for the first account with shares.
    public let account: Guid?
    public let from: Day
    public let to: Day
    /// What buying costs is a part of what the shares have cost.
    public let capitalizes: Bool
    /// The word in "Action" that marks what buying or selling has cost.
    public let feeWord: String

    public init(account: Guid?, from: Day, to: Day, capitalizes: Bool = true, feeWord: String = "Fee") {
        (self.account, self.from, self.to, self.capitalizes, self.feeWord) = (account, from, to, capitalizes, feeWord)
    }

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case opened, bought, sold, soldShort, soldMoreShort, coveredShort, dividend, dividendOwed, reinvested, returned, distribution, gain, split, merged, other
    }

    public struct Sums: Codable, Equatable, Sendable {
        public let paid: Amount, dividend: Amount, sold: Amount, fees: Amount, soldCost: Amount, gross: Amount, net: Amount, written: Amount

        public init(paid: Amount, dividend: Amount, sold: Amount, fees: Amount, soldCost: Amount, gross: Amount, net: Amount, written: Amount) {
            (self.paid, self.dividend, self.sold, self.fees, self.soldCost, self.gross, self.net, self.written) = (paid, dividend, sold, fees, soldCost, gross, net, written)
        }
    }

    public struct Step: Codable, Equatable, Sendable {
        public let id: Guid
        public let day: Day
        public let words: String
        public let kind: Kind
        /// "-50", and how many there are now.
        public let moved: String, left: String
        public let sums: Sums
        /// Of all that is left, and of one of them.
        public let cost: Amount, each: Amount
        public let soFar: Amount, withDividends: Amount

        public init(id: Guid, day: Day, words: String, kind: Kind, moved: String, left: String, sums: Sums, cost: Amount, each: Amount, soFar: Amount, withDividends: Amount) {
            (self.id, self.day, self.words, self.kind, self.moved, self.left) = (id, day, words, kind, moved, left)
            (self.sums, self.cost, self.each, self.soFar, self.withDividends) = (sums, cost, each, soFar, withDividends)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// Nil when the book has no shares.
        public let account: Guid?
        public let name: String
        public let code: String
        public let currency: String
        public let steps: [Step]
        public let total: Sums
        public let complete: Bool

        public init(account: Guid?, name: String, code: String, currency: String, steps: [Step], total: Sums, complete: Bool) {
            (self.account, self.name, self.code, self.currency, self.steps, self.total, self.complete) = (account, name, code, currency, steps, total, complete)
        }
    }
}
