// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Entries made, changed and removed by hand.
extension LocalBook {
    func createEntry(_ call: CreateEntry) async throws -> CreateEntry.Reply {
        let store = try opened().store
        if try await store.transactions().contains(where: { $0.guid == call.id }) { return .init(transactionId: call.id) }
        let description = Self.tidy(call.description)
        guard !description.isEmpty else { throw Self.invalid(say("Add a description.")) }
        let splits = try await checked(call.sides, in: store)
        try await saving {
            _ = try await store.post(
                date: call.date.rawValue, description: description, splits: splits, number: Self.tidy(call.number),
                notes: Self.tidy(call.notes), as: call.id, ids: ids)
        }
        return .init(transactionId: call.id)
    }

    /// The sides of something new, if they are fit for the book.
    func checked(_ sides: [EntrySide], in store: BookStore) async throws -> [StoredSplit] {
        guard sides.count >= 2, Set(sides.map(\.accountId)).count >= 2 else { throw Self.invalid(say("Choose two different accounts.")) }
        let splits = try sides.map { side in
            StoredSplit(accountGuid: side.accountId, value: try Self.money(side.amount), memo: Self.tidy(side.memo))
        }
        guard splits.allSatisfy({ $0.value.num != 0 }) else { throw Self.invalid(say("The amount must be more than zero.")) }
        guard try splits.reduce(Money.zero, { try Self.sum($0, $1.value) }).num == 0 else { throw Self.unequal }
        try await check(sides.map(\.accountId), in: store)
        return splits
    }

    func changeEntry(_ call: ChangeEntry) async throws -> ChangeEntry.Reply {
        let store = try opened().store
        let found = try await stored(call.transactionId, in: store)
        try await checkIsFree(found, in: store)
        // It counts on the day that it was paid.
        if call.date.rawValue != found.date.prefix(10), try await store.isCashBasis() == true { try await checkPaysNothing(found, in: store) }
        let description = Self.tidy(call.description)
        guard !description.isEmpty || found.description.isEmpty else { throw Self.invalid(say("Add a description.")) }

        var changes: [SplitChange] = [], removed: Set<Guid> = [], added: [StoredSplit] = []
        if let sides = call.sides {
            guard sides.count >= 2 else { throw Self.invalid(say("A transaction needs two sides.")) }
            // Its amount belongs to an invoice, which would no longer add up.
            guard found.lots.isEmpty || !Self.differ(sides, found) else {
                throw Self.invalid(say("This paid an invoice or a bill. Open that, take the payment back, and record it again."))
            }
            let foreign = Set(try await store.foreignAccounts().keys)
            let kept = Set(sides.compactMap(\.splitId))
            removed = Set(found.splits.compactMap(\.guid)).subtracting(kept)
            var touched = found.splits.filter { $0.guid.map(removed.contains) ?? true }.map(\.accountGuid)
            var accounts: [Guid] = [], total = Money.zero
            for side in sides {
                let value = try Self.money(side.amount), memo = Self.tidy(side.memo)
                total = try Self.sum(total, value)
                guard let id = side.splitId else {
                    guard value.num != 0 else { throw Self.invalid(say("The amount must be more than zero.")) }
                    added.append(StoredSplit(accountGuid: side.accountId, value: value, guid: ids.guid(), memo: memo))
                    accounts.append(side.accountId)
                    continue
                }
                guard let split = found.splits.first(where: { $0.guid == id }) else {
                    throw ToolFailure(code: .conflict, message: say("This transaction has changed. Open it again."), retryable: false)
                }
                let isMoved = side.accountId != split.accountGuid, isOther = value.normalized() != split.value.normalized()
                if isMoved { accounts.append(side.accountId) }
                if isMoved || isOther { touched.append(split.accountGuid) }
                if isMoved || isOther || memo != split.memo {
                    changes.append(SplitChange(guid: id, accountGuid: side.accountId, value: isOther ? value : split.value, memo: memo))
                }
            }
            guard foreign.isDisjoint(with: touched) else {
                throw Self.invalid(say("The part in another currency can only be changed in desktop GnuCash for now."))
            }
            guard total.num == 0 else { throw Self.unequal }
            try await check(accounts, in: store)
        }
        let (number, notes) = (call.number.map(Self.tidy), call.notes.map(Self.tidy))
        let (final, gone, new) = (changes, removed, added)
        try await saving {
            try await store.changeTransaction(
                found.guid, date: call.date.rawValue, description: description, splits: final, removing: gone, adding: new,
                number: number, notes: notes)
        }
        return .init(transactionId: found.guid)
    }

    func voidEntry(_ call: VoidEntry) async throws -> VoidEntry.Reply {
        let store = try opened().store
        let found = try await stored(call.transactionId, in: store)
        try await checkIsFree(found, in: store)
        try await checkPaysNothing(found, in: store)
        let reason = Self.tidy(call.reason)
        guard !reason.isEmpty else { throw Self.invalid(say("Say why it is voided.")) }
        // "2027-06-16 09:30:00 +0000", as GnuCash writes a moment.
        let now = clock.now().formatted(.iso8601).replacing("T", with: " ").replacing("Z", with: " +0000")
        try await saving { try await store.voidTransaction(call.transactionId, reason: reason, voidTime: now) }
        return .init(transactionId: call.transactionId)
    }

    func unvoidEntry(_ id: Guid) async throws -> UnvoidEntry.Reply {
        let store = try opened().store
        guard try await stored(id, in: store).voided else { throw Self.invalid(say("This transaction is not voided.")) }
        try await saving { try await store.unvoidTransaction(id) }
        return .init(transactionId: id)
    }

    func deleteEntry(_ id: Guid) async throws -> DeleteEntry.Reply {
        let store = try opened().store
        let found = try await stored(id, in: store)
        try await checkIsFree(found, in: store)
        try await checkPaysNothing(found, in: store)
        try await saving { try await store.deleteTransaction(id) }
        return .init(transactionId: id)
    }

    /// Without its payment, an invoice would say something else than the accounts.
    private func checkPaysNothing(_ found: StoredTransaction, in store: BookStore) async throws {
        guard !found.lots.isEmpty else { return }
        let all = try await store.documents()
        guard let paid = all.first(where: { $0.payments.contains { $0.id == found.guid } }) else { return }
        let whole = all.first { BookStore.isPart(paid, of: $0) } ?? paid
        throw Self.invalid(whole.kind.pick(
            say("This paid invoice \(whole.number). Open that and take the payment back."),
            say("This paid bill \(whole.number). Open that and take the payment back."),
            say("This paid expense voucher \(whole.number). Open that and take the payment back.")))
    }

    private static func differ(_ sides: [EntrySide], _ found: StoredTransaction) -> Bool {
        guard sides.count == found.splits.count else { return true }
        for side in sides {
            guard let split = found.splits.first(where: { $0.guid == side.splitId }), split.accountGuid == side.accountId,
                  let value = try? money(side.amount), value.normalized() == split.value.normalized() else { return true }
        }
        return false
    }

    private static func money(_ amount: Amount) throws -> Money { try Money.parseHalfUp(amount.rawValue, fraction: 100) }
    private static var unequal: ToolFailure { invalid(say("The two sides are not the same amount.")) }

    private static func tidy(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
    }

    private func checkIsFree(_ found: StoredTransaction, in store: BookStore) async throws {
        guard !found.voided, try await store.readOnlyReason(of: found.guid) == nil else {
            throw ToolFailure(
                code: .conflict, message: say("GnuCash has locked this transaction, so it cannot be changed."), retryable: false)
        }
    }

    /// Every one can hold a transaction in the book's currency.
    private func check(_ accounts: [Guid], in store: BookStore) async throws {
        let foreign = try await store.foreignAccounts()
        for id in accounts {
            guard let account = try await store.account(id), account.accountType != "ROOT" else {
                throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
            }
            guard !account.placeholder else {
                throw Self.invalid(say("\"\(account.name)\" only groups other accounts. Choose one inside it."))
            }
            guard foreign[id] == nil else {
                throw Self.invalid(say("\"\(account.name)\" is in another currency. That is not possible here yet."))
            }
        }
    }
}
