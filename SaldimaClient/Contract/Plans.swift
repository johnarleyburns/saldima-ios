// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A transaction that happens again and again: what GnuCash calls a scheduled transaction.
public struct Plan: Codable, Equatable, Identifiable, Sendable {
    /// One way in which it repeats. The 5th and the 20th of each month are two.
    public struct Rule: Codable, Hashable, Sendable {
        /// The words are the ones in the file, without their spaces.
        public enum Period: String, Codable, Sendable {
            case once, day, week, month, endOfMonth, nthWeekday, lastWeekday, year
        }

        /// What becomes of a Saturday or Sunday.
        public enum Weekend: String, Codable, CaseIterable, Sendable { case none, back, forward }

        public let period: Period
        public let every: Int
        public let start: Day
        public let weekend: Weekend

        public init(_ period: Period, every: Int = 1, start: Day, weekend: Weekend = .none) {
            (self.period, self.every, self.start, self.weekend) = (period, every, start, weekend)
        }
    }

    public enum End: Codable, Equatable, Sendable {
        case never
        case on(Day)
        /// So many more, from now on.
        case after(Int)
    }

    public struct Side: Codable, Equatable, Sendable {
        public let accountId: Guid
        public let amount: Amount
        public let memo: String
        /// Formulas for what goes in and what goes out, instead of the amount.
        public let debit: String?
        public let credit: String?

        public init(accountId: Guid, amount: Amount, memo: String, debit: String? = nil, credit: String? = nil) {
            (self.accountId, self.amount, self.memo, self.debit, self.credit) = (accountId, amount, memo, debit, credit)
        }

        public var isFormula: Bool { debit != nil || credit != nil }
    }

    public let id: Guid
    public let name: String
    /// What each transaction says.
    public let description: String
    public let number: String
    public let notes: String
    public let isOn: Bool
    /// Entered without asking, when the app is opened.
    public let entersItself: Bool
    public let daysAhead: Int
    public let remindDays: Int
    public let start: Day
    /// The next one that has not been entered or skipped.
    public let next: Day?
    public let end: End
    public let rules: [Rule]
    public let sides: [Side]
    /// What its amounts are in. Nil for the book's own currency.
    public let currency: String?
    /// False with a formula or another currency.
    public let isPlain: Bool
    /// False with shares, or a formula that cannot be read. Only GnuCash can enter it.
    public let canEnter: Bool
    /// The letters in its formulas, which somebody has to fill in each time.
    public let asks: [String]

    public init(
        id: Guid, name: String, description: String, number: String, notes: String, isOn: Bool, entersItself: Bool, daysAhead: Int, remindDays: Int,
        start: Day, next: Day?, end: End, rules: [Rule], sides: [Side], isPlain: Bool, canEnter: Bool = true, asks: [String] = [],
        currency: String? = nil
    ) {
        self.currency = currency
        (self.id, self.name, self.description, self.number, self.notes) = (id, name, description, number, notes)
        (self.isOn, self.entersItself, self.daysAhead, self.remindDays) = (isOn, entersItself, daysAhead, remindDays)
        (self.start, self.next, self.end, self.rules, self.sides, self.isPlain) = (start, next, end, rules, sides, isPlain)
        (self.canEnter, self.asks) = (canEnter, asks)
    }
}

/// All plans, and which of them wait for a decision.
public struct ListPlans: ToolCall, Equatable {
    public static let name = "list_plans"
    public init() {}

    /// The oldest of a plan that is due, as they are decided one after the other.
    public struct Due: Codable, Equatable, Sendable {
        public let plan: Guid
        public let day: Day
        /// With the ones after it that are due too.
        public let count: Int
        /// What moves this time. Nil when nobody knows yet.
        public let amount: Amount?
        /// Put off in desktop GnuCash, and due by itself.
        public let isPostponed: Bool

        public init(plan: Guid, day: Day, count: Int, amount: Amount? = nil, isPostponed: Bool = false) {
            (self.plan, self.day, self.count, self.amount, self.isPostponed) = (plan, day, count, amount, isPostponed)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let plans: [Plan]
        public let due: [Due]
        /// Only said, as their day has not come.
        public let soon: [Due]

        public init(currency: String, plans: [Plan], due: [Due], soon: [Due]) {
            (self.currency, self.plans, self.due, self.soon) = (currency, plans, due, soon)
        }
    }
}

/// A new plan, or everything about one that is there. Without any sides, the ones of a plan that is not plain are left alone.
public struct SavePlan: ToolCall, Equatable {
    public static let name = "save_plan"
    public let plan: Plan
    public let isNew: Bool

    public init(plan: Plan, isNew: Bool) { (self.plan, self.isNew) = (plan, isNew) }

    public struct Reply: Codable, Equatable, Sendable {
        public let id: Guid
        public init(id: Guid) { self.id = id }
    }
}

/// Takes a plan away. What it entered stays.
public struct DeletePlan: ToolCall, Equatable {
    public static let name = "delete_plan"
    public let id: Guid
    public init(id: Guid) { self.id = id }
    public typealias Reply = SavePlan.Reply
}

/// Enters what is due on this day, or skips it for good.
public struct EnterPlanned: ToolCall, Equatable {
    public static let name = "enter_planned"
    public let plan: Guid
    public let day: Day
    public let isSkipped: Bool
    /// What was typed for each letter that it asks for.
    public let letters: [String: String]

    public init(plan: Guid, day: Day, isSkipped: Bool = false, letters: [String: String] = [:]) {
        (self.plan, self.day, self.isSkipped, self.letters) = (plan, day, isSkipped, letters)
    }

    public typealias Reply = SavePlan.Reply
}

/// Enters what the plans that need no asking have due.
public struct EnterAutomatic: ToolCall, Equatable {
    public static let name = "enter_automatic"
    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public struct Entry: Codable, Equatable, Sendable {
            public let name: String
            public let day: Day
            public init(name: String, day: Day) { (self.name, self.day) = (name, day) }
        }

        public let entries: [Entry]
        public init(entries: [Entry]) { self.entries = entries }
    }
}
