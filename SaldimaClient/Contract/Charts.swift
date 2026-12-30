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

    public enum View: String, Codable, CaseIterable, Identifiable, Sendable {
        case overTime
        /// How the whole is divided between the accounts.
        case divided
        /// Only of income and expenses.
        case weekdays
        public var id: Self { self }
    }

    public var view = View.overTime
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
    /// Where the worth of other currencies and shares comes from.
    public var prices = ReportChoices.Prices.nearest
    /// Parts of each day's whole instead of amounts.
    public var hasShares = false
    public var look = Look.bars
    public var isStacked = true
    /// The assets and the debts, or the income and the expenses.
    public var hasBoth = true
    /// What is left of them.
    public var hasNet = true
    /// Of an average balance: the accounts in the chosen ones too.
    public var includesChildren = true
    /// Of an average balance: what only goes from one of its accounts to another is not money in and out.
    public var leavesOutInner = false

    /// Of a forecast: the least that it will be from each day on.
    public var hasLowest = false
    /// Of a forecast: what should always be left, as a line, and what is saved for on top of it. Nil for no line.
    public var reserve: Amount?
    public var goal: Amount?

    /// Where the prices of a chart of prices come from.
    public enum Quotes: String, Codable, CaseIterable, Identifiable, Sendable {
        /// What shares were bought and sold for, the mean of that, and the prices in the book.
        case paid, mean, list
        public var id: Self { self }
    }

    /// Of a chart of prices: of what, and in what. Nil for the first shares in the book, and for its own currency.
    public var unit: UnitCard?
    public var currency: UnitCard?
    public var quotes = Quotes.paid
    /// How many shares one dollar buys.
    public var isTurned = false

    public init() {}

    /// As GnuCash starts this one.
    public static func usual(for report: ReportName) -> ChartChoices {
        var choices = ChartChoices()
        if report == .balanceForecast { (choices.step, choices.look) = (.day, .line) }
        if report == .priceChart { choices.look = .line }
        return choices
    }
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
            /// A currency or a kind of shares, and what one of them was worth.
            case unit, price
            case part(StatementPart)
            case other, net, moneyIn, moneyOut
            /// Of a balance.
            case average, highest, lowest
            /// Of a forecast.
            case balance, reserve, goal
            /// Seven amounts, Sunday first, and no points.
            case weekdays
        }

        public let kind: Kind
        /// Of the account.
        public let name: String
        /// One for each point. An average balance has it first, and then what belongs to it.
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
        /// Of a chart of prices: what there is to choose from, and what was taken.
        public let units: [UnitCard]?
        public let unit: UnitCard?
        /// The book has accounts in other currencies or shares, and their prices matter here.
        public var hasPrices = false

        public init(currency: String, points: [Point], series: [Series], totals: [Amount], complete: Bool, units: [UnitCard]? = nil, unit: UnitCard? = nil) {
            (self.currency, self.points, self.series, self.totals, self.complete, self.units, self.unit) = (currency, points, series, totals, complete, units, unit)
        }
    }
}
