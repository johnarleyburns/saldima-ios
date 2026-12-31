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
    /// Nil for one that only GnuCash can say.
    public let step: CreateBudget.Step?

    public init(id: Guid, name: String, notes: String, periods: [Period], step: CreateBudget.Step?) {
        (self.id, self.name, self.notes, self.periods, self.step) = (id, name, notes, periods, step)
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
        /// What is planned in the account's own currency, and which one that is.
        public let own: Amount?
        public let unit: String?

        public init(accountId: Guid, name: String, planned: Amount?, happened: Amount, note: String, own: Amount? = nil, unit: String? = nil) {
            (self.own, self.unit) = (own, unit)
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
    /// Takes the amounts, the notes and the periods of this one instead.
    public let copied: Guid?

    public init(id: Guid, title: String, first: Day, step: Step, count: Int, start: Start, copied: Guid? = nil) {
        self.copied = copied
        (self.id, self.title, self.first, self.step, self.count, self.start) = (id, title, first, step, count, start)
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let id: Guid
        public init(id: Guid) { self.id = id }
    }
}

public struct ChangeBudget: ToolCall, Equatable {
    public static let name = "change_budget"
    public let id: Guid
    public let title: String
    public let notes: String
    public let first: Day
    /// Nil keeps the kind of its periods.
    public let step: CreateBudget.Step?
    public let count: Int

    public init(id: Guid, title: String, notes: String, first: Day, step: CreateBudget.Step?, count: Int) {
        (self.id, self.title, self.notes, self.first, self.step, self.count) = (id, title, notes, first, step, count)
    }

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
    /// Changes what is planned already, by the amount. Nil puts the amount in its place.
    public let change: Change?

    public enum Change: String, Codable, CaseIterable, Sendable { case add, percent }

    public struct Note: Codable, Equatable, Sendable {
        public let period: Int
        public let text: String
        public init(period: Int, text: String) { (self.period, self.text) = (period, text) }
    }

    public init(budget: Guid, accountId: Guid, periods: [Int], amount: Amount?, note: Note? = nil, change: Change? = nil) {
        self.change = change
        (self.budget, self.accountId, self.periods, self.amount, self.note) = (budget, accountId, periods, amount, note)
    }

    public typealias Reply = CreateBudget.Reply
}

/// Plans what happened before, for as many periods from a day on.
public struct FillBudget: ToolCall, Equatable {
    public static let name = "fill_budget"
    public let budget: Guid
    /// Nil for everything that was earned and spent.
    public let accountId: Guid?
    public let from: Day
    /// Each period gets the same.
    public let isEven: Bool
    /// How many digits stay. Nil for all.
    public let digits: Int?

    public init(budget: Guid, accountId: Guid?, from: Day, isEven: Bool, digits: Int?) {
        (self.budget, self.accountId, self.from, self.isEven, self.digits) = (budget, accountId, from, isEven, digits)
    }

    public typealias Reply = CreateBudget.Reply
}

/// What can be chosen for a report about a budget. It starts as GnuCash starts.
public struct BudgetChoices: Codable, Equatable, Sendable {
    /// Nil for the one that today is in.
    public var budget: Guid?
    /// Periods, counted from 0. Nil for the whole budget.
    public var first: Int?
    public var last: Int?
    /// Each period with all before it.
    public var addsUp = false
    /// Of the chart. Nil for all expenses.
    public var account: Guid?
    /// Of the balance sheet: what there was before, and what the budget adds.
    public var tellsNew = true
    /// What is before and after the chosen periods, put together.
    public var hasBefore = false
    public var hasAfter = false
    /// What is written about the plan of a period.
    public var showsNotes = true

    public init() {}
}

public struct RunBudget: ToolCall, Equatable {
    public static let name = "run_budget"

    public let report: ReportName
    public let choices: ReportChoices
    public let budgeting: BudgetChoices

    public init(_ report: ReportName, choices: ReportChoices = .init(), budgeting: BudgetChoices = .init()) {
        (self.report, self.choices, self.budgeting) = (report, choices, budgeting)
    }

    /// Income, debts and equity as positive.
    public struct Cell: Codable, Equatable, Sendable {
        public let planned: Amount
        public let happened: Amount
        public let difference: Amount

        public init(planned: Amount, happened: Amount, difference: Amount) { (self.planned, self.happened, self.difference) = (planned, happened, difference) }
    }

    public struct Line: Codable, Equatable, Sendable {
        /// Nil for the total of its part.
        public let account: Guid?
        public let name: String
        public let part: StatementPart
        public let depth: Int
        /// One for each period that was asked for.
        public let cells: [Cell]
        public let total: Cell
        /// Of all periods before and after them.
        public var before: Cell?, after: Cell?
        public var notes: [String] = []

        public init(account: Guid?, name: String, part: StatementPart, depth: Int, cells: [Cell], total: Cell) {
            (self.account, self.name, self.part, self.depth, self.cells, self.total) = (account, name, part, depth, cells, total)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        /// All there are, and which one this is. Nil when there is none.
        public let budgets: [BudgetCard]
        public let budget: BudgetCard?
        public let first: Int
        public let last: Int
        /// Of a statement.
        public let rows: [RunReport.Row]
        public let lines: [Line]
        public let complete: Bool
        /// Prices matter here, and what a statement counted with.
        public var hasPrices = false
        public var rates: [RunReport.Rate] = []

        public init(currency: String, budgets: [BudgetCard], budget: BudgetCard?, first: Int, last: Int, rows: [RunReport.Row], lines: [Line], complete: Bool) {
            (self.currency, self.budgets, self.budget, self.first, self.last) = (currency, budgets, budget, first, last)
            (self.rows, self.lines, self.complete) = (rows, lines, complete)
        }
    }
}
