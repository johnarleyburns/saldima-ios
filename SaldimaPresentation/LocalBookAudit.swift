// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

extension LocalBook {
    func audit() async throws -> AuditBook.Reply {
        let store = try opened().store, today = when.dayOf(clock.now()), own = try await currency(of: store), foreign = try await store.foreignAccounts()
        let fine = try Set(fineFindings())
        // Somebody said so for the tax return, or it writes invoices.
        let use = try books.tax(of: opened().id) == nil ? nil : taxNotes().settings.use, writes = try await business(.invoice).documents.isEmpty == false
        let isBusiness = use.map { $0.isBusiness || $0 == .rental } ?? writes
        var found = try await store.audit(today: today.rawValue, isBusiness: isBusiness, isUnplaced: { Self.isUnplaced($0) }).compactMap { one -> AuditBook.Finding? in
            guard let kind = AuditBook.Kind(rawValue: one.kind.rawValue) else { return nil }
            return .init(
                id: one.key, kind: kind, transactionId: one.transaction, splitId: one.split, accountId: one.account, betterId: one.better, otherId: one.other,
                day: one.day.flatMap(Day.init), words: one.words, amount: try one.amount.map(Self.cents), usual: try one.usual.map(Self.cents),
                currency: one.account.flatMap { foreign[$0]?.code } ?? own, isFine: fine.contains(one.key), count: one.count)
        }
        for kind in [BusinessKind.invoice, .bill] {
            for one in try await business(kind).documents where !one.isCreditNote {
                guard let due = one.due, let money = try? Money.parseExact(one.open.rawValue), money.num > 0, try due < today && daysBetween(due.rawValue, today.rawValue) > 30 else { continue }
                let id = "overdue|\(one.id)"
                found.append(.init(
                    id: id, kind: .overdue, day: due, words: "\(one.partnerName) \(one.number)", amount: one.open, currency: one.currency, isFine: fine.contains(id)))
            }
        }
        return .init(findings: found)
    }

    func setFine(_ call: SetFine) async throws -> SetFine.Reply {
        var all = try fineFindings().filter { $0 != call.findingId }
        // What is about an entry that is long gone does no harm, but it does not have to grow for ever.
        if call.isFine { all = all.suffix(4_999) + [call.findingId] }
        let id = try opened().id, data = try JSONEncoder().encode(all)
        try await saving { try books.saveFine(data, of: id) }
        return .init()
    }

    private func fineFindings() throws -> [String] {
        guard let data = try books.fine(of: opened().id) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    /// Only to where the same money can lie, and nothing that a bank or an invoice depends on.
    func moveSides(_ call: MoveSides) async throws -> MoveSides.Reply {
        guard !call.moves.isEmpty else { return .init() }
        let store = try opened().store, foreign = try await store.foreignAccounts(), accounts = Dictionary(Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account) }) { one, _ in one }
        let all = Dictionary(try await store.transactions().map { ($0.guid, $0) }) { one, _ in one }
        for move in call.moves {
            guard let one = all[move.transactionId], let side = one.splits.first(where: { $0.guid == move.splitId }) else {
                throw ToolFailure(code: .conflict, message: say("This transaction has changed. Open it again."), retryable: false)
            }
            try await checkIsFree(one, in: store)
            guard let to = accounts[move.accountId], to.accountType != "ROOT" else {
                throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
            }
            guard !to.placeholder else { throw Self.invalid(say("\"\(to.name)\" only groups other accounts. Choose one inside it.")) }
            guard one.lots.isEmpty else { throw Self.invalid(say("This paid an invoice or a bill. Open that, take the payment back, and record it again.")) }
            guard side.reconcileState != "y", foreign[side.accountGuid]?.code == foreign[move.accountId]?.code else { throw ToolFailure(code: .conflict, message: say("This transaction has changed. Open it again."), retryable: false) }
        }
        try await saving { try await store.move(call.moves.map { ($0.transactionId, $0.splitId, $0.accountId) }) }
        return .init()
    }
}
