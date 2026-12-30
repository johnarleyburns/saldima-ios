// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Starts as GnuCash starts.
public struct LotChoices: Codable, Equatable, Sendable {
    /// Nil for all of them.
    public var accounts: Set<Guid>?
    public var prices = ReportChoices.Prices.before
    /// Lots of which nothing is left, when something was sold in this time.
    public var showsClosed = true
    /// Accounts without any lot, and those that have no shares on the last day.
    public var showsUnsorted = false
    public var showsEmpty = true
    /// What was kept for more than this counts as long, in years.
    public var years = 1.0

    public enum Ages: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, gains, sales
        public var id: Self { self }
    }

    /// What is told apart by how long it was kept.
    public var ages = Ages.gains
    /// The gain as a part of the cost.
    public var hasReturns = false
    /// Every purchase and sale of a lot.
    public var showsEntries = false

    public enum Warning: String, Codable, CaseIterable, Identifiable, Sendable {
        case mixed, belowZero, untitled, gains, unsorted, balance
        public var id: Self { self }
    }

    public var warnings: Set<Warning> = [.mixed, .belowZero, .gains, .unsorted, .balance]
    public var showsOnlyDoubtful = false
    /// Every purchase and sale that is in no lot.
    public var listsUnsorted = false

    public init() {}
}

/// Shares by when they were bought, for what is taxed by how long they were kept.
public struct RunShareLots: ToolCall, Equatable {
    public static let name = "run_share_lots"

    public let from: Day
    public let to: Day
    public let choices: LotChoices

    public init(from: Day, to: Day, choices: LotChoices = .init()) { (self.from, self.to, self.choices) = (from, to, choices) }

    public struct Sums: Codable, Equatable, Sendable {
        public let bought: Amount, soldCost: Amount, sold: Amount
        /// Gains of what was sold within a year, and of what was kept for longer.
        public let short: Amount, long: Amount
        /// What is left on the last day.
        public let cost: Amount, value: Amount, openShort: Amount, openLong: Amount
        /// The part of what was sold that was kept for longer.
        public var soldCostLong = Amount("0.00")!, soldLong = Amount("0.00")!, soldCostShort = Amount("0.00")!, soldShort = Amount("0.00")!
        /// Both together.
        public var gain = Amount("0.00")!, openGain = Amount("0.00")!
        /// Gains as hundredths of a percent of the cost.
        public var returned: Int?, openReturned: Int?

        public init(bought: Amount, soldCost: Amount, sold: Amount, short: Amount, long: Amount, cost: Amount, value: Amount, openShort: Amount, openLong: Amount) {
            (self.bought, self.soldCost, self.sold, self.short, self.long) = (bought, soldCost, sold, short, long)
            (self.cost, self.value, self.openShort, self.openLong) = (cost, value, openShort, openLong)
        }
    }

    /// One purchase or sale.
    public struct Entry: Codable, Equatable, Sendable {
        public let day: Day
        /// "-20" when they were sold, and what is left after it.
        public let shares: String, left: String
        public let value: Amount
        /// What those had cost that were sold.
        public let cost: Amount?
        public let gain: Amount?
        public let isLong: Bool

        public init(day: Day, shares: String, left: String, value: Amount, cost: Amount?, gain: Amount?, isLong: Bool) {
            (self.day, self.shares, self.left, self.value, self.cost, self.gain, self.isLong) = (day, shares, left, value, cost, gain, isLong)
        }
    }

    public struct Lot: Codable, Equatable, Sendable {
        public let title: String
        public let opened: Day
        /// Nil while something is left.
        public let closed: Day?
        /// What is left: "17.5".
        public let shares: String
        public let sums: Sums
        /// Hundredths of a percent in a year, of what was sold and of what is left. Nil when there is nothing to say.
        public let rate: Int?, openRate: Int?
        /// It was bought more than once, so how long it was kept is not certain.
        public let isMixed: Bool
        public var entries: [Entry] = []
        public var dropsBelowZero = false
        /// The gain that is written in the book, where it is not the one of the sales.
        public var written: Amount?

        public init(title: String, opened: Day, closed: Day?, shares: String, sums: Sums, rate: Int?, openRate: Int?, isMixed: Bool) {
            (self.title, self.opened, self.closed, self.shares, self.sums, self.rate, self.openRate, self.isMixed) = (title, opened, closed, shares, sums, rate, openRate, isMixed)
        }
    }

    public struct Row: Codable, Equatable, Sendable {
        public let account: Guid
        public let name: String
        public let code: String
        public let lots: [Lot]
        public let sums: Sums
        public var rate: Int?, openRate: Int?
        /// Purchases and sales in no lot, and how many shares the account has where its lots have more or less.
        public var loose: [Entry] = []
        public var held: String?

        public init(account: Guid, name: String, code: String, lots: [Lot], sums: Sums) {
            (self.account, self.name, self.code, self.lots, self.sums) = (account, name, code, lots, sums)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let rows: [Row]
        public let total: Sums
        public let complete: Bool
        /// Purchases and sales that are in no lot.
        public let loose: Int

        public init(currency: String, rows: [Row], total: Sums, complete: Bool, loose: Int) {
            (self.currency, self.rows, self.total, self.complete, self.loose) = (currency, rows, total, complete, loose)
        }
    }
}

/// Puts every purchase and sale that is in no lot into one, the oldest shares first. The amounts stay what they are.
public struct MakeShareLots: ToolCall, Equatable {
    public static let name = "make_share_lots"

    /// Nil for all of them.
    public let accounts: Set<Guid>?

    public init(accounts: Set<Guid>? = nil) { self.accounts = accounts }

    public struct Reply: Codable, Equatable, Sendable {
        public let made: Int

        public init(made: Int) { self.made = made }
    }
}
