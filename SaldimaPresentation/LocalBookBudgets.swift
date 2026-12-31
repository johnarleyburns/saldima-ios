// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// What was planned, beside what happened.
extension LocalBook {
    func budgets() async throws -> ListBudgets.Reply {
        let store = try opened().store
        var cards: [BudgetCard] = []
        for one in try await store.budgets() {
            let periods = try await store.budgetPeriods(one).map { BudgetCard.Period(from: try Self.dayOf($0.from), to: try Self.dayOf($0.to)) }
            cards.append(.init(id: one.guid, name: one.name, notes: one.description, periods: periods, step: Self.step(of: one.recurrence)))
        }
        return .init(currency: try await store.bookCurrency()?.code ?? "USD", budgets: cards)
    }

    func budget(_ call: GetBudget) async throws -> GetBudget.Reply {
        let store = try opened().store, book = try await found(call.id, in: store)
        guard !book.periods.isEmpty, call.period.map(book.periods.indices.contains) ?? true else { throw Self.goneBudget }
        let range = call.period.map { $0...$0 } ?? 0...(book.periods.count - 1), overview = try book.overview(range)
        return .init(
            currency: try await store.bookCurrency()?.code ?? "USD",
            sections: try overview.sections.map { section in
                .init(
                    part: Self.part(section.part), planned: try Self.cents(section.planned), happened: try Self.cents(section.happened),
                    rows: try section.rows.map {
                        let own = try book.planned(of: $0.account, range)
                        return .init(
                            accountId: $0.account, name: $0.name, planned: try $0.planned.map(Self.cents), happened: try Self.cents($0.happened), note: $0.note,
                            own: $0.planned == nil ? nil : try own.map { try Self.cents($0.amount) }, unit: own?.unit)
                    })
            },
            complete: !book.leavesSomeOut)
    }

    func createBudget(_ call: CreateBudget) async throws -> CreateBudget.Reply {
        let store = try opened().store
        if try await store.budget(call.id) != nil { return .init(id: call.id) }
        let title = Self.trimmed(call.title)
        guard !title.isEmpty else { throw Self.invalid(say("Give the budget a name.")) }
        guard (1...60).contains(call.count) else { throw Self.invalid(say("A budget has 1 to 60 periods.")) }
        var days = Self.recurrence(call.step, from: call.first), notes = ""
        if let copied = call.copied {
            guard let old = try await store.budget(copied) else { throw Self.goneBudget }
            days = old.recurrence
            (days.start, notes) = (call.first.rawValue, old.description)
        }
        let draft = BudgetDraft(name: title, description: notes, periodCount: call.count, recurrence: days)
        try await saving {
            _ = try await store.createBudget(draft, as: call.id, ids: ids)
            if let copied = call.copied { return try await store.saveBudgetAmounts(call.id, edits: store.budgetEdits(from: copied, periods: call.count)) }
            guard call.start != .empty else { return }
            try await store.saveBudgetAmounts(call.id, edits: store.budgetBook(call.id).lastYear(isEven: call.start == .lastYearEven, coins: Money.coins(of: currency(of: store))))
        }
        return .init(id: call.id)
    }

    func changeBudget(_ call: ChangeBudget) async throws -> ChangeBudget.Reply {
        let store = try opened().store, title = Self.trimmed(call.title)
        guard let old = try await store.budget(call.id) else { throw Self.goneBudget }
        guard !title.isEmpty else { throw Self.invalid(say("Give the budget a name.")) }
        guard (1...60).contains(call.count) else { throw Self.invalid(say("A budget has 1 to 60 periods.")) }
        var days = call.step.map { Self.recurrence($0, from: call.first) } ?? old.recurrence
        (days.start, days.weekendAdjust) = (call.first.rawValue, old.recurrence.weekendAdjust)
        let draft = BudgetEditDraft(
            name: title, description: Self.trimmed(call.notes), periodCount: call.count,
            recurrence: call.first.rawValue == old.recurrence.start && call.step == Self.step(of: old.recurrence) ? nil : days)
        try await saving { try await store.updateBudget(call.id, with: draft) }
        return .init(id: call.id)
    }

    func deleteBudget(_ id: Guid) async throws -> DeleteBudget.Reply {
        let store = try opened().store
        _ = try await found(id, in: store)
        try await saving { try await store.deleteBudget(id) }
        return .init(id: id)
    }

    func planAmount(_ call: PlanAmount) async throws -> PlanAmount.Reply {
        let store = try opened().store, book = try await found(call.budget, in: store)
        guard call.periods.allSatisfy(book.periods.indices.contains) else { throw Self.goneBudget }
        guard let account = try await store.account(call.accountId), let part = ReportPart(accountType: account.accountType) else {
            throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
        }
        // In the account's own currency.
        guard try await store.foreignAccounts()[account.guid]?.isCurrency != false else {
            throw Self.invalid(say("Shares cannot be planned for."))
        }
        let own = try await currency(of: store), unit = try await store.foreignAccounts()[account.guid]?.code ?? own
        let amount = try call.amount.map { amount in
            let typed = try Money.parse(amount.rawValue, in: unit)
            return part.isCreditNormal ? typed.negated() : typed
        }
        if let change = call.change {
            guard let amount = call.amount else { throw Self.invalid(say("That is not an amount.")) }
            let cells = try await store.budgetCells(call.budget, of: account.guid), coins = Money.coins(of: unit)
            let by: BudgetChange = switch change {
            case .add: .adding(try part.isCreditNormal ? Money.parse(amount.rawValue, in: unit).negated() : Money.parse(amount.rawValue, in: unit))
            case .percent: .percent(Mils.of(amount) ?? 0)
            }
            let edits = try book.changed(account.guid, in: call.periods, by: by, cells, coins: coins)
            try await saving { try await store.saveBudgetAmounts(call.budget, edits: edits) }
            return .init(id: call.budget)
        }
        let edits = call.periods.map {
            BookStore.BudgetAmountEdit(accountGuid: account.guid, periodIndex: $0, amount: amount, note: $0 == call.note?.period ? call.note.map { Self.trimmed($0.text) } : nil)
        }
        try await saving { try await store.saveBudgetAmounts(call.budget, edits: edits) }
        return .init(id: call.budget)
    }

    func fillBudget(_ call: FillBudget) async throws -> FillBudget.Reply {
        let store = try opened().store, book = try await found(call.budget, in: store)
        if let id = call.accountId, try await store.foreignAccounts()[id]?.isCurrency == false { throw Self.invalid(say("Shares cannot be planned for.")) }
        let edits = try book.past(
            await store.budgetPeriods(book.budget, from: call.from.rawValue), isEven: call.isEven, digits: call.digits, of: call.accountId,
            coins: Money.coins(of: await currency(of: store)))
        guard edits.contains(where: { $0.amount != nil }) else { throw Self.invalid(say("Nothing happened in these days.")) }
        try await saving { try await store.saveBudgetAmounts(call.budget, edits: edits) }
        return .init(id: call.budget)
    }

    private static func recurrence(_ step: CreateBudget.Step, from first: Day) -> Recurrence {
        let (period, every): (PeriodType, Int) = switch step {
        case .week: (.week, 1)
        case .twoWeeks: (.week, 2)
        case .month: (.month, 1)
        case .quarter: (.month, 3)
        case .year: (.year, 1)
        }
        return Recurrence(periodType: period, multiplier: every, start: first.rawValue)
    }

    private static func step(of days: Recurrence) -> CreateBudget.Step? {
        switch (days.periodType, days.multiplier) {
        case (.week, 1): .week
        case (.week, 2): .twoWeeks
        case (.month, 1): .month
        case (.month, 3): .quarter
        case (.year, 1), (.month, 12): .year
        default: nil
        }
    }

    private func found(_ id: Guid, in store: BookStore) async throws -> BudgetBook {
        guard try await store.budget(id) != nil else { throw Self.goneBudget }
        return try await store.budgetBook(id)
    }

    private static var goneBudget: ToolFailure { ToolFailure(code: .notFound, message: say("This is no longer in your book."), retryable: false) }
    private static func trimmed(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)) }

    private static func dayOf(_ text: String) throws -> Day {
        guard let day = Day(text) else { throw ClientError.badReply }
        return day
    }
}

// MARK: - Reports

extension LocalBook {
    func budgetReport(_ call: RunBudget) async throws -> RunBudget.Reply {
        let store = try opened().store, cards = try await budgets(), today = when.dayOf(clock.now())
        let card = cards.budgets.first { $0.id == call.budgeting.budget } ?? cards.budgets.first { $0.periods.contains { $0.from <= today && today <= $0.to } } ?? cards.budgets.last
        guard let card, !card.periods.isEmpty else {
            return .init(currency: cards.currency, budgets: cards.budgets, budget: nil, first: 0, last: 0, rows: [], lines: [], complete: true)
        }
        let book = try await store.budgetBook(card.id), end = card.periods.count - 1
        var (first, last) = (min(max(call.budgeting.first ?? 0, 0), end), min(max(call.budgeting.last ?? end, 0), end))
        if last < first { last = first }
        var lines: [RunBudget.Line] = [], rows: [RunReport.Row] = []
        let choices = call.choices, range = first...last, source = Self.source(choices.prices), isStatement = [.budgetIncome, .budgetBalance].contains(call.report)
        // A plan is worth what it was when its time began, and a flow what it was at the end.
        let start = book.eve(of: call.report == .budgetIncome ? first : 0)
        let priced = try isStatement ? book.priced(on: start, source) : call.report == .budgetFlow ? book.priced(on: book.periods[first].to, source) : book
        let some = isStatement ? priced.only(choices.accounts) : priced
        switch call.report {
        case .budgetReport:
            var options = BudgetReportOptions()
            (options.range, options.accounts, options.includesChildren, options.levels) = (range, choices.accounts, choices.includesChildren, choices.levels)
            (options.isFlat, options.showsUnused, options.addsUp) = (choices.isFlat, choices.showsUnused, call.budgeting.addsUp)
            (options.hasBefore, options.hasAfter, options.hasTotal) = (call.budgeting.hasBefore, call.budgeting.hasAfter, true)
            let table = try book.table(options)
            lines = try table.rows.map { row in
                var cells: [RunBudget.Cell] = [], before: RunBudget.Cell?, after: RunBudget.Cell?, total: RunBudget.Cell?
                for (column, cell) in zip(table.columns, row.cells) {
                    switch column {
                    case .period: cells.append(try Self.cell(cell))
                    case .before: before = try Self.cell(cell)
                    case .after: after = try Self.cell(cell)
                    case .total: total = try Self.cell(cell)
                    }
                }
                var line = RunBudget.Line(account: row.account, name: row.name, part: Self.part(row.part), depth: row.depth, cells: cells, total: total ?? cells[0])
                (line.before, line.after) = (before, after)
                if call.budgeting.showsNotes { line.notes = range.compactMap { book.notes[row.account]?[$0] }.filter { !$0.isEmpty } }
                return line
            }
        case .budgetFlow:
            (first, last) = (first, first)
            for (part, found) in try priced.flow(first, of: choices.accounts) where !found.isEmpty {
                func line(_ account: Guid?, _ name: String, _ planned: Money, _ happened: Money) throws -> RunBudget.Line {
                    let cell = try Self.cell(.init(budget: part.turned(planned), actual: part.turned(happened)))
                    return .init(account: account, name: name, part: Self.part(part), depth: 0, cells: [cell], total: cell)
                }
                lines += try found.map { try line($0.account, $0.path, $0.budget, $0.actual) }
                lines.append(try line(nil, "", found.map(\.budget).reduce(.zero, Money.add), found.map(\.actual).reduce(.zero, Money.add)))
            }
        case .budgetChart:
            let cells = try call.budgeting.account.map { try book.line(of: $0, range, addsUp: call.budgeting.addsUp) } ?? book.expenses(range, addsUp: call.budgeting.addsUp)
            var account: Account?
            if let id = call.budgeting.account { account = try await store.account(id) }
            if !cells.isEmpty {
                let shown = try cells.map(Self.cell)
                lines = [.init(
                    account: account?.guid, name: account?.name ?? "", part: account.flatMap { ReportPart(accountType: $0.accountType) }.map(Self.part) ?? .expenses, depth: 0,
                    cells: shown, total: shown[shown.count - 1])]
            }
        case .budgetIncome:
            var options = IncomeStatementOptions()
            (options.table, options.hasIncomeFirst) = (Self.table(choices), choices.hasIncomeFirst)
            (options.headings, options.totals) = (Self.parts(without: choices.untitled), Self.parts(without: choices.untotalled))
            rows = try some.incomeStatement(range, options).map(Self.row)
        case .budgetBalance:
            (first, last) = (0, end)
            var options = BudgetBook.BalanceOptions()
            (options.table, options.tellsNew) = (Self.table(choices), call.budgeting.tellsNew)
            rows = try some.balanceSheet(options).map(Self.row)
        default: throw Self.invalid(say("This report is not about a budget."))
        }
        var reply = RunBudget.Reply(
            currency: cards.currency, budgets: cards.budgets, budget: card, first: first, last: last, rows: rows, lines: lines, complete: !priced.leavesSomeOut)
        reply.hasPrices = book.hasOtherUnits && (isStatement || call.report == .budgetFlow)
        if isStatement, choices.showsRates {
            reply.rates = try book.rates(on: start, source).map { .init(unit: $0.unit, worth: [try $0.worth.map { try Self.shortened($0, atLeast: 2) }]) }
        }
        return reply
    }

    private static func cell(_ cell: BudgetTable.Cell) throws -> RunBudget.Cell {
        .init(planned: try cents(cell.budget), happened: try cents(cell.actual), difference: try cents(cell.difference))
    }
}
