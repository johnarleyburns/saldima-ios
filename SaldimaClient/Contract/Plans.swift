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

        public init(accountId: Guid, amount: Amount, memo: String) {
            (self.accountId, self.amount, self.memo) = (accountId, amount, memo)
        }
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
    /// False with a formula or another currency, which only GnuCash can enter.
    public let isPlain: Bool

    public init(
        id: Guid, name: String, description: String, number: String, notes: String, isOn: Bool, entersItself: Bool, daysAhead: Int, remindDays: Int,
        start: Day, next: Day?, end: End, rules: [Rule], sides: [Side], isPlain: Bool
    ) {
        (self.id, self.name, self.description, self.number, self.notes) = (id, name, description, number, notes)
        (self.isOn, self.entersItself, self.daysAhead, self.remindDays) = (isOn, entersItself, daysAhead, remindDays)
        (self.start, self.next, self.end, self.rules, self.sides, self.isPlain) = (start, next, end, rules, sides, isPlain)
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

        public init(plan: Guid, day: Day, count: Int) { (self.plan, self.day, self.count) = (plan, day, count) }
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

/// A new plan, or everything about one that is there. The sides of one that is not plain are left alone.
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

    public init(plan: Guid, day: Day, isSkipped: Bool = false) { (self.plan, self.day, self.isSkipped) = (plan, day, isSkipped) }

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
