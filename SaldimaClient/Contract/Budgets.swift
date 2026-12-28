// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A plan for what comes in and goes out, period by period.
public struct BudgetCard: Codable, Equatable, Identifiable, Sendable {
    public struct Period: Codable, Equatable, Sendable {
        public let from: Day
        public let to: Day
        public init(from: Day, to: Day) { (self.from, self.to) = (from, to) }
    }

    public let id: Guid
    public let name: String
    public let notes: String
    public let periods: [Period]

    public init(id: Guid, name: String, notes: String, periods: [Period]) {
        (self.id, self.name, self.notes, self.periods) = (id, name, notes, periods)
    }
}

public struct ListBudgets: ToolCall, Equatable {
    public static let name = "list_budgets"
    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let budgets: [BudgetCard]
        public init(currency: String, budgets: [BudgetCard]) { (self.currency, self.budgets) = (currency, budgets) }
    }
}

/// One period of a budget, counted from 0, or all of them.
public struct GetBudget: ToolCall, Equatable {
    public static let name = "get_budget"
    public let id: Guid
    public let period: Int?
    public init(id: Guid, period: Int?) { (self.id, self.period) = (id, period) }

    public struct Row: Codable, Equatable, Sendable {
        public let accountId: Guid
        public let name: String
        public let planned: Amount?
        public let happened: Amount
        public let note: String

        public init(accountId: Guid, name: String, planned: Amount?, happened: Amount, note: String) {
            (self.accountId, self.name, self.planned, self.happened, self.note) = (accountId, name, planned, happened, note)
        }
    }

    public struct Section: Codable, Equatable, Sendable {
        public let part: StatementPart
        public let planned: Amount
        public let happened: Amount
        public let rows: [Row]

        public init(part: StatementPart, planned: Amount, happened: Amount, rows: [Row]) {
            (self.part, self.planned, self.happened, self.rows) = (part, planned, happened, rows)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let sections: [Section]
        /// False when something in another currency could not be counted.
        public let complete: Bool

        public init(currency: String, sections: [Section], complete: Bool) { (self.currency, self.sections, self.complete) = (currency, sections, complete) }
    }
}

public struct CreateBudget: ToolCall, Equatable {
    public static let name = "create_budget"

    public enum Step: String, Codable, CaseIterable, Sendable { case week, twoWeeks, month, quarter, year }
    /// What the amounts are to begin with.
    public enum Start: String, Codable, CaseIterable, Sendable { case empty, lastYear, lastYearEven }

    /// Becomes the budget's own, so sending it again changes nothing.
    public let id: Guid
    public let title: String
    public let first: Day
    public let step: Step
    public let count: Int
    public let start: Start

    public init(id: Guid, title: String, first: Day, step: Step, count: Int, start: Start) {
        (self.id, self.title, self.first, self.step, self.count, self.start) = (id, title, first, step, count, start)
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let id: Guid
        public init(id: Guid) { self.id = id }
    }
}

/// Its days stay as they are.
public struct ChangeBudget: ToolCall, Equatable {
    public static let name = "change_budget"
    public let id: Guid
    public let title: String
    public let notes: String
    public let count: Int

    public init(id: Guid, title: String, notes: String, count: Int) { (self.id, self.title, self.notes, self.count) = (id, title, notes, count) }

    public typealias Reply = CreateBudget.Reply
}

public struct DeleteBudget: ToolCall, Equatable {
    public static let name = "delete_budget"
    public let id: Guid
    public init(id: Guid) { self.id = id }
    public typealias Reply = CreateBudget.Reply
}

/// What is planned for one account in some periods. No amount means that nothing is.
public struct PlanAmount: ToolCall, Equatable {
    public static let name = "plan_amount"
    public let budget: Guid
    public let accountId: Guid
    public let periods: [Int]
    /// Income, debts and equity as positive.
    public let amount: Amount?
    /// Nil keeps what is there.
    public let note: Note?

    public struct Note: Codable, Equatable, Sendable {
        public let period: Int
        public let text: String
        public init(period: Int, text: String) { (self.period, self.text) = (period, text) }
    }

    public init(budget: Guid, accountId: Guid, periods: [Int], amount: Amount?, note: Note? = nil) {
        (self.budget, self.accountId, self.periods, self.amount, self.note) = (budget, accountId, periods, amount, note)
    }

    public typealias Reply = CreateBudget.Reply
}
