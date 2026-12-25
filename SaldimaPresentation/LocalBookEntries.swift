// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Entries made, changed and removed by hand.
extension LocalBook {
    func createEntry(_ call: CreateEntry) async throws -> CreateEntry.Reply {
        let store = try opened().store
        if try await store.transactions().contains(where: { $0.guid == call.id }) { return .init(transactionId: call.id) }
        let amount = try Money.parseHalfUp(call.amount.rawValue, fraction: 100)
        guard amount.num > 0 else { throw Self.invalid("The amount must be more than zero.") }
        let description = Self.tidy(call.description)
        guard !description.isEmpty else { throw Self.invalid("Add a description.") }
        guard call.from != call.to else { throw Self.invalid("Choose two different accounts.") }
        try await check([call.from, call.to], in: store)
        try await saving {
            _ = try await store.post(
                date: call.date.rawValue, description: description,
                splits: [
                    StoredSplit(accountGuid: call.to, value: amount),
                    StoredSplit(accountGuid: call.from, value: amount.negated()),
                ],
                as: call.id, ids: ids)
        }
        return .init(transactionId: call.id)
    }

    func changeEntry(_ call: ChangeEntry) async throws -> ChangeEntry.Reply {
        let store = try opened().store
        let found = try await stored(call.transactionId, in: store)
        try await checkIsFree(found, in: store)
        let foreign = try await store.foreignAccounts()
        var changes: [SplitChange] = []
        for side in call.sides {
            guard let split = found.splits.first(where: { $0.guid == side.splitId }) else {
                throw ToolFailure(code: .conflict, message: "This transaction has changed. Open it again.", retryable: false)
            }
            let value = try Money.parseHalfUp(side.amount.rawValue, fraction: 100)
            guard value.normalized() != split.value.normalized() || side.accountId != split.accountGuid else { continue }
            guard foreign[split.accountGuid] == nil else {
                throw Self.invalid("The part in another currency can only be changed in desktop GnuCash for now.")
            }
            if side.accountId != split.accountGuid { try await check([side.accountId], in: store) }
            changes.append(SplitChange(guid: side.splitId, accountGuid: side.accountId, value: value))
        }
        let total = try found.splits.reduce(Money.zero) { total, split in
            try Self.sum(total, changes.first { $0.guid == split.guid }?.value ?? split.value)
        }
        guard changes.isEmpty || total.num == 0 else { throw Self.invalid("The two sides are not the same amount.") }
        let description = Self.tidy(call.description)
        guard !description.isEmpty || found.description.isEmpty else { throw Self.invalid("Add a description.") }
        let final = changes
        try await saving {
            try await store.changeTransaction(
                found.guid, date: call.date.rawValue, description: description, splits: final)
        }
        return .init(transactionId: found.guid)
    }

    func deleteEntry(_ id: Guid) async throws -> DeleteEntry.Reply {
        let store = try opened().store
        try await checkIsFree(try await stored(id, in: store), in: store)
        try await saving { try await store.deleteTransaction(id) }
        return .init(transactionId: id)
    }

    private static func tidy(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
    }

    private func checkIsFree(_ found: StoredTransaction, in store: BookStore) async throws {
        guard !found.voided, try await store.readOnlyReason(of: found.guid) == nil else {
            throw ToolFailure(
                code: .conflict, message: "GnuCash has locked this transaction, so it cannot be changed.", retryable: false)
        }
    }

    /// Every one can hold a transaction in the book's currency.
    private func check(_ accounts: [Guid], in store: BookStore) async throws {
        let foreign = try await store.foreignAccounts()
        for id in accounts {
            guard let account = try await store.account(id), account.accountType != "ROOT" else {
                throw ToolFailure(code: .notFound, message: "That account is no longer in your book.", retryable: false)
            }
            guard !account.placeholder else {
                throw Self.invalid("\"\(account.name)\" only groups other accounts. Choose one inside it.")
            }
            guard foreign[id] == nil else {
                throw Self.invalid("\"\(account.name)\" is in another currency. That is not possible here yet.")
            }
        }
    }
}
