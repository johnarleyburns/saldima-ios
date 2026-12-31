// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The budget that is looked at, one period at a time.
@MainActor
@Observable
public final class BudgetModel {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let name: String
        /// "$80.00 of $100.00", and the note below it.
        public let detail: String
        public let note: String
        /// "$20.00 left"
        public let rest: String
        public let isOver: Bool
        /// Of what was planned, from 0 to 1. Nil when nothing was.
        public let share: Double?
        let planned: Amount?
        /// The currency of the plan, when it is not the book's own.
        var unit: String?
        public var spoken: String { [name, detail, rest, note].filter { !$0.isEmpty }.joined(separator: ", ") }
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public let part: StatementPart
        public let title: String
        public let total: Row
        public let rows: [Row]
        public var id: String { part.rawValue }
    }

    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?

    private var known: (book: String, reply: ListBudgets.Reply)?
    private var shown: (budget: Guid, period: Int?, reply: GetBudget.Reply)?
    private var chosen: Guid?
    /// Nil is the whole budget. Not set at all is the period of today.
    private var place: Int??
    private var turn = 0
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let ids: any IDGenerator
    private let when: WhenText

    public init(tools: any ToolCaller, overview: OverviewModel, clock: any Clock, ids: any IDGenerator, when: WhenText) {
        (self.tools, self.overview, self.clock, self.ids, self.when) = (tools, overview, clock, ids, when)
    }

    // MARK: Which one

    private var today: Day { when.dayOf(clock.now()) }

    private var reply: ListBudgets.Reply? {
        guard let known, let book = overview.overview?.book.id, known.book == book else { return nil }
        return known.reply
    }

    public var isKnown: Bool { reply != nil }
    public var budgets: [BudgetCard] { reply?.budgets ?? [] }
    public var isUsed: Bool { !budgets.isEmpty }

    /// The chosen one, or the one that today is in, or the newest.
    public var budget: BudgetCard? {
        budgets.first { $0.id == chosen } ?? budgets.first { Self.period(of: today, in: $0) != nil }
            ?? budgets.max { ($0.periods.last?.to.rawValue ?? "") < ($1.periods.last?.to.rawValue ?? "") }
    }

    private static func period(of day: Day, in budget: BudgetCard) -> Int? { budget.periods.firstIndex { $0.from <= day && day <= $0.to } }

    /// Nil for the whole budget.
    public var period: Int? {
        guard let budget else { return nil }
        if let place { return place.flatMap { budget.periods.indices.contains($0) ? $0 : nil } }
        return Self.period(of: today, in: budget) ?? 0
    }

    public func choose(_ id: Guid) async {
        (chosen, place) = (id, nil)
        await loadShown()
    }

    public func choose(period: Int?) async {
        place = .some(period)
        await loadShown()
    }

    public func title(ofPeriod index: Int) -> String {
        guard let budget, budget.periods.indices.contains(index) else { return "" }
        return when.span(budget.periods[index].from, budget.periods[index].to)
    }

    public var periodTitle: String { period.map(title(ofPeriod:)) ?? say("Whole budget") }
    public var canGoBack: Bool { (period ?? 0) > 0 }
    public var canGoOn: Bool { period.map { $0 + 1 < (budget?.periods.count ?? 0) } ?? false }

    // MARK: What it says

    /// For the front page: "December 2026: $900.00 of $1,000.00 spent"
    public var summary: String {
        guard let budget else { return "" }
        guard let now, now.budget == budget.id else { return budget.name }
        guard let spent = now.reply.sections.first(where: { $0.part == .expenses }), AmountText.direction(spent.planned) != .zero else { return budget.name }
        return say("\(text(spent.happened)) of \(text(spent.planned)) spent, \(now.title)")
    }

    /// The period of today, whatever is looked at.
    private var now: (budget: Guid, title: String, reply: GetBudget.Reply)?

    public var sections: [Section] {
        guard let budget, let shown, shown.budget == budget.id, shown.period == period else { return [] }
        return shown.reply.sections.map { section in
            Section(
                part: section.part, title: ReportModel.title(of: section.part),
                // Without any plan there is nothing to be over.
                total: row(.init(accountId: budget.id, name: say("Total"), planned: section.rows.contains { $0.planned != nil } ? section.planned : nil, happened: section.happened, note: ""), section.part),
                rows: section.rows.map { row($0, section.part) })
        }
    }

    public var isLoaded: Bool { shown.map { $0.budget == budget?.id && $0.period == period } ?? false }
    public var caveat: String? { shown?.reply.complete == false ? say("Some foreign balances have no exchange rate and are not counted.") : nil }

    private func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply?.currency ?? "USD") }

    private func row(_ row: GetBudget.Row, _ part: StatementPart) -> Row {
        guard let planned = row.planned else {
            return Row(id: row.accountId, name: row.name, detail: say("Not planned"), note: row.note, rest: text(row.happened), isOver: false, share: nil, planned: nil, unit: row.unit)
        }
        let (plan, real) = (Double(planned.rawValue) ?? 0, Double(row.happened.rawValue) ?? 0)
        let left = BusinessModel.sum([planned]).flatMap { plan in BusinessModel.sum([row.happened]).flatMap { try? Money.subtract(plan, $0) } } ?? .zero
        let size = (try? (left.num < 0 ? left.negated() : left).written()).flatMap(Amount.init).map(text) ?? ""
        // More than was planned is only bad when it was spent.
        let rest = switch (part, left.num) {
        case (.expenses, 0): say("Used up")
        case (.expenses, 1...): say("\(size) left")
        case (.expenses, _): say("\(size) over")
        case (_, 0): say("Reached")
        case (_, 1...): say("\(size) to go")
        case (_, _): say("\(size) more")
        }
        return Row(
            id: row.accountId, name: row.name, detail: say("\(text(row.happened)) of \(text(planned))"), note: row.note, rest: rest,
            isOver: part == .expenses && left.num < 0, share: plan > 0 ? min(max(real / plan, 0), 1) : nil, planned: row.own ?? planned, unit: row.unit)
    }

    // MARK: Loading

    public func load() async {
        guard let book = overview.overview?.book.id else { return }
        do {
            let found = try await tools.call(ListBudgets())
            guard overview.overview?.book.id == book else { return }
            if known?.book != book { (chosen, place, shown, now) = (nil, nil, nil, nil) }
            (known, trouble) = ((book, found), nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
            return
        }
        await loadShown()
    }

    private func loadShown() async {
        turn += 1
        let turn = turn, period = period
        guard let budget else { return (shown, now) = (nil, nil) }
        do {
            let found = try await tools.call(GetBudget(id: budget.id, period: period))
            guard turn == self.turn else { return }
            (shown, trouble) = ((budget.id, period, found), nil)
            guard let current = Self.period(of: today, in: budget) else { return now = nil }
            let fresh = current == period ? found : try await tools.call(GetBudget(id: budget.id, period: current))
            if turn == self.turn { now = (budget.id, title(ofPeriod: current), fresh) }
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: Planning

    /// For how long an amount is planned.
    public enum Reach: Hashable, CaseIterable, Sendable {
        case one, onwards, all

        public var title: String {
            switch self {
            case .one: say("Only this time")
            case .onwards: say("This time and all after it")
            case .all: say("Every time")
            }
        }
    }

    /// "Planned", or in which currency.
    public func plannedTitle(_ row: Row) -> String { row.unit.map { say("Planned in \($0)") } ?? say("Planned") }

    public func planned(_ row: Row) -> String { row.planned.map { AmountText.typed($0.rawValue) } ?? "" }

    /// Accounts to plan for that are not in the list yet.
    public func choices(search: String) -> CategoryList {
        overview.overview.map { .everything($0, except: nil, search: search, anyCurrency: true) } ?? CategoryList(nothing: ())
    }

    /// A row for one that has none yet.
    public func row(for account: Guid) -> Row? {
        if let there = sections.flatMap(\.rows).first(where: { $0.id == account }) { return there }
        return overview.account(account).map { one in
            Row(id: account, name: one.name, detail: "", note: "", rest: "", isOver: false, share: nil, planned: nil, unit: one.currency == overview.overview?.book.currency ? nil : one.currency)
        }
    }

    /// How what is typed is meant.
    public enum How: Hashable, CaseIterable, Sendable {
        case set, add, percent

        public var title: String {
            switch self {
            case .set: say("Plan this amount")
            case .add: say("Add this amount")
            case .percent: say("Change by percent")
            }
        }
    }

    /// Every period that is meant, and a minus makes it less.
    public func change(_ typed: String, how: How, for account: Guid, _ reach: Reach) async -> Bool {
        guard let budget else { return false }
        let unit = how == .percent ? "" : overview.account(account)?.currency ?? ""
        guard let amount = Mils.read(typed, in: unit).flatMap(Mils.amount) else {
            problem = say("That is not an amount.")
            return false
        }
        return await work(PlanAmount(budget: budget.id, accountId: account, periods: periods(reach), amount: amount, change: how == .percent ? .percent : .add))
    }

    /// Plans what happened from a day on. Of one account, or of all that was earned and spent.
    public func fill(_ account: Guid?, from day: Date, isEven: Bool, digits: Int?) async -> Bool {
        guard let budget else { return false }
        return await work(FillBudget(budget: budget.id, accountId: account, from: when.dayOf(day), isEven: isEven, digits: digits))
    }

    /// One year before the budget starts.
    public var usualPast: Date { Calendar(identifier: .gregorian).date(byAdding: .year, value: -1, to: firstDate) ?? firstDate }

    /// GnuCash's "Remaining to Budget": what comes in and has no purpose yet. What is put aside or paid back has one.
    public var leftToPlan: String? {
        guard let budget, let shown, shown.budget == budget.id, shown.period == period, shown.reply.sections.contains(where: { $0.rows.contains { $0.planned != nil } }) else { return nil }
        let left = try? shown.reply.sections.reduce(Money.zero) { sum, section in
            let planned = try Money.parseExact(section.planned.rawValue)
            return switch section.part {
            case .income, .liabilities, .equity: try Money.add(sum, planned)
            default: try Money.subtract(sum, planned)
            }
        }
        return left.flatMap { try? $0.written() }.flatMap(Amount.init).map(text)
    }

    private func periods(_ reach: Reach) -> [Int] {
        let first = period ?? 0, all = Array((budget?.periods ?? []).indices)
        return switch period == nil ? .all : reach {
        case .one: [first]
        case .onwards: Array(all.dropFirst(first))
        case .all: all
        }
    }

    /// Nothing typed takes the plan away. True when it is saved.
    public func plan(_ typed: String, note: String, for account: Guid, _ reach: Reach) async -> Bool {
        guard let budget else { return false }
        let amount = AmountText.read(typed, in: overview.account(account)?.currency ?? "")
        guard amount != nil || typed.allSatisfy(\.isWhitespace) else {
            problem = say("That is not an amount.")
            return false
        }
        // The note belongs to the period that is looked at.
        return await work(PlanAmount(budget: budget.id, accountId: account, periods: periods(reach), amount: amount, note: period.map { .init(period: $0, text: note) }))
    }

    public func create(_ title: String, first: Date, step: CreateBudget.Step, count: Int, start: CreateBudget.Start, copied: Guid? = nil) async -> Bool {
        let id = ids.guid()
        guard await work(CreateBudget(id: id, title: title, first: when.dayOf(first), step: step, count: count, start: start, copied: copied), thenLoad: false) else { return false }
        (chosen, place) = (id, nil)
        await load()
        return true
    }

    public func change(_ title: String, notes: String, first: Date, step: CreateBudget.Step?, count: Int) async -> Bool {
        guard let budget else { return false }
        return await work(ChangeBudget(id: budget.id, title: title, notes: notes, first: when.dayOf(first), step: step, count: count))
    }

    public func delete() async {
        guard let budget, await work(DeleteBudget(id: budget.id), thenLoad: false) else { return }
        (chosen, place) = (nil, nil)
        await load()
    }

    public var firstDate: Date { budget?.periods.first.flatMap { when.date(of: $0.from) } ?? usualStart }

    /// A copy is mostly for the time after: "Budget 2026" becomes "Budget 2027" and begins a year later.
    public var next: (title: String, first: Date) {
        guard let budget, let first = budget.periods.first?.from, let last = budget.periods.last?.to else { return (usualTitle, usualStart) }
        let year = String(first.rawValue.prefix(4)), after = String((Int(year) ?? 0) + 1)
        guard budget.name.contains(year), (360...371).contains(first.days(to: last)), let day = Day(after + first.rawValue.dropFirst(4)), let date = when.date(of: day) else {
            return (say("Copy of \(budget.name)"), firstDate)
        }
        return (budget.name.replacing(year, with: after), date)
    }

    /// The first day of this year, where most budgets begin.
    public var usualStart: Date { when.date(of: Day(String(today.rawValue.prefix(4)) + "-01-01") ?? today) ?? clock.now() }
    public var usualTitle: String { say("Budget \(String(today.rawValue.prefix(4)))") }

    private func work<Call: ToolCall>(_ call: Call, thenLoad: Bool = true) async -> Bool {
        guard !isWorking else { return false }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            _ = try await tools.call(call)
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return false
        }
        if thenLoad { await load() }
        return true
    }
}
