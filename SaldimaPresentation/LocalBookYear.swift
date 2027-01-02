// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Closing the books at the end of a year, and mending them.
extension LocalBook {
    func checkBook(_ call: CheckBook) async throws -> CheckBook.Reply {
        let store = try opened().store, ids = ids
        let found = call.repairs ? try await saving { try await store.repair(ids: ids) } : try await store.faults()
        return .init(unbalanced: found.unbalanced, lost: found.lost, uneven: found.uneven, empty: found.empty, idle: found.idle)
    }

    func yearClosing(_ day: Day) async throws -> GetYearClosing.Reply {
        let found = try await opened().store.yearClosing(on: day.rawValue)
        return .init(
            parts: try found.parts.map { .init(isIncome: $0.isIncome, currency: $0.currency, amount: try Self.cents($0.isIncome ? $0.total.negated() : $0.total)) },
            past: found.past.compactMap { past in Day(past.day).map { .init(day: $0, words: past.words, income: past.income, expenses: past.expenses) } })
    }

    func closeYear(_ call: CloseYear) async throws -> CloseYear.Reply {
        let store = try opened().store, ids = ids
        guard try await !store.yearClosing(on: call.on.rawValue).parts.isEmpty else { throw Self.invalid(say("There is nothing to close on that day.")) }
        for place in [call.income, call.expenses] {
            guard try await store.account(place)?.accountType == "EQUITY" else { throw Self.invalid(say("Choose an equity account.")) }
        }
        _ = try await saving { try await store.closeYear(on: call.on.rawValue, income: call.income, expenses: call.expenses, words: call.words, ids: ids) }
        return try await yearClosing(call.on)
    }

    func reopenYear(_ day: Day) async throws -> ReopenYear.Reply {
        let store = try opened().store
        guard try await store.yearClosing(on: day.rawValue).past.contains(where: { $0.day == day.rawValue }) else { throw Self.invalid(say("There is nothing to close on that day.")) }
        try await saving { try await store.reopenYear(closedOn: day.rawValue) }
        return try await yearClosing(day)
    }
}
