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
            cards.append(.init(id: one.guid, name: one.name, notes: one.description, periods: periods))
        }
        return .init(currency: try await store.bookCurrency()?.code ?? "USD", budgets: cards)
    }

    func budget(_ call: GetBudget) async throws -> GetBudget.Reply {
        let store = try opened().store, book = try await found(call.id, in: store)
        guard !book.periods.isEmpty, call.period.map(book.periods.indices.contains) ?? true else { throw Self.goneBudget }
        let overview = try book.overview(call.period.map { $0...$0 } ?? 0...(book.periods.count - 1))
        return .init(
            currency: try await store.bookCurrency()?.code ?? "USD",
            sections: try overview.sections.map { section in
                .init(
                    part: Self.part(section.part), planned: try Self.cents(section.planned), happened: try Self.cents(section.happened),
                    rows: try section.rows.map {
                        .init(accountId: $0.account, name: $0.name, planned: try $0.planned.map(Self.cents), happened: try Self.cents($0.happened), note: $0.note)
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
        let (period, every): (PeriodType, Int) = switch call.step {
        case .week: (.week, 1)
        case .twoWeeks: (.week, 2)
        case .month: (.month, 1)
        case .quarter: (.month, 3)
        case .year: (.year, 1)
        }
        let draft = BudgetDraft(name: title, periodCount: call.count, recurrence: Recurrence(periodType: period, multiplier: every, start: call.first.rawValue))
        try await saving {
            _ = try await store.createBudget(draft, as: call.id, ids: ids)
            guard call.start != .empty else { return }
            try await store.saveBudgetAmounts(call.id, edits: store.budgetBook(call.id).lastYear(isEven: call.start == .lastYearEven))
        }
        return .init(id: call.id)
    }

    func changeBudget(_ call: ChangeBudget) async throws -> ChangeBudget.Reply {
        let store = try opened().store, title = Self.trimmed(call.title)
        _ = try await found(call.id, in: store)
        guard !title.isEmpty else { throw Self.invalid(say("Give the budget a name.")) }
        guard (1...60).contains(call.count) else { throw Self.invalid(say("A budget has 1 to 60 periods.")) }
        try await saving { try await store.updateBudget(call.id, with: .init(name: title, description: Self.trimmed(call.notes), periodCount: call.count)) }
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
        guard try await store.foreignAccounts()[account.guid] == nil else {
            throw Self.invalid(say("\"\(account.name)\" is in another currency. That is not possible here yet."))
        }
        let amount = try call.amount.map { amount in
            let typed = try Money.parseHalfUp(amount.rawValue, fraction: 100)
            return part.isCreditNormal ? typed.negated() : typed
        }
        let edits = call.periods.map {
            BookStore.BudgetAmountEdit(accountGuid: account.guid, periodIndex: $0, amount: amount, note: $0 == call.note?.period ? call.note.map { Self.trimmed($0.text) } : nil)
        }
        try await saving { try await store.saveBudgetAmounts(call.budget, edits: edits) }
        return .init(id: call.budget)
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
