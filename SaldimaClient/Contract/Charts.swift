// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Everything that can be chosen for a chart. It starts as GnuCash starts.
public struct ChartChoices: Codable, Equatable, Sendable {
    public enum Step: String, Codable, CaseIterable, Identifiable, Sendable {
        case day, week, twoWeeks, month, quarter, halfYear, year
        public var id: Self { self }
    }

    public enum Order: String, Codable, CaseIterable, Identifiable, Sendable {
        case amount, code, name
        public var id: Self { self }
    }

    public enum Look: String, Codable, CaseIterable, Identifiable, Sendable {
        case bars, line
        public var id: Self { self }
    }

    /// How the whole is divided between the accounts, instead of how it changed.
    public var isDivided = false
    /// Nil for all.
    public var levels: Int? = 2
    /// Nil for all of the kind.
    public var accounts: Set<Guid>?
    public var order = Order.amount
    /// What is more is put together. Nil for GnuCash's: eight, or seven when it is divided.
    public var maximum: Int?
    public var step = Step.month
    public var average: Step?
    public var hasLongNames = false
    /// Parts of each day's whole instead of amounts.
    public var hasShares = false
    public var look = Look.bars
    public var isStacked = true
    /// The assets and the debts, or the income and the expenses.
    public var hasBoth = true
    /// What is left of them.
    public var hasNet = true

    public init() {}
}

public struct RunChart: ToolCall, Equatable {
    public static let name = "run_chart"

    public let report: ReportName
    public let from: Day
    public let to: Day
    public let choices: ChartChoices

    public init(_ report: ReportName, from: Day, to: Day, choices: ChartChoices = .init()) {
        (self.report, self.from, self.to, self.choices) = (report, from, to, choices)
    }

    /// An evening, or a time with its first day.
    public struct Point: Codable, Equatable, Sendable {
        public let from: Day?
        public let to: Day

        public init(from: Day?, to: Day) { (self.from, self.to) = (from, to) }
    }

    public struct Series: Codable, Equatable, Sendable {
        public enum Kind: Codable, Hashable, Sendable {
            case account(Guid)
            case part(StatementPart)
            case other, net
        }

        public let kind: Kind
        /// Of the account.
        public let name: String
        /// One for each point.
        public let amounts: [Amount]
        /// Of the whole, which is one. Empty when a negative amount leaves no whole to divide.
        public let shares: [Double]

        public init(kind: Kind, name: String, amounts: [Amount], shares: [Double]) {
            (self.kind, self.name, self.amounts, self.shares) = (kind, name, amounts, shares)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let points: [Point]
        public let series: [Series]
        /// Of each point.
        public let totals: [Amount]
        /// False when something in another currency could not be counted.
        public let complete: Bool

        public init(currency: String, points: [Point], series: [Series], totals: [Amount], complete: Bool) {
            (self.currency, self.points, self.series, self.totals, self.complete) = (currency, points, series, totals, complete)
        }
    }
}
