// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What was decided about one bank transaction.
public enum BankEntry: Equatable, Sendable {
    /// A new transaction. `amount` is what the bank account gets; the other
    /// account gets the opposite. Without `bankId` it did not come from a bank.
    case add(bankId: String?, date: String, description: String, account: Guid, other: Guid, amount: Money)
    /// It is this one, which is in the book already.
    case match(bankId: String, transaction: Guid)
}

extension BookStore {
    /// Records all of them with one save, and returns their transactions in order.
    /// If the save fails, close this store: it is ahead of the file.
    public func record(_ entries: [BankEntry], ids: any IDGenerator) throws -> [Guid] {
        guard let document else { throw BookStoreError.cannotOpen }
        let accounts = Set(document.accounts().map(\.guid))
        // Everything is checked before anything changes.
        for entry in entries {
            switch entry {
            case .add(_, _, _, let account, let other, _):
                for id in [account, other] where !accounts.contains(id) { throw JournalError.unknownAccount(id) }
            case .match(_, let transaction):
                guard document.transaction(transaction) != nil else {
                    throw JournalError.unknownTransaction(transaction)
                }
            }
        }
        let recorded = entries.map { entry in
            switch entry {
            case .add(let bankId, let date, let description, let account, let other, let amount):
                let guid = ids.guid()
                document.postTransaction(
                    guid: guid, date: date, description: description,
                    splits: [
                        (accountGuid: account, value: amount, splitGuid: ids.guid()),
                        (accountGuid: other, value: amount.negated(), splitGuid: ids.guid()),
                    ])
                if let bankId { document.setTransactionSimplefinId(guid, simplefinId: bankId) }
                return guid
            case .match(let bankId, let transaction):
                document.setTransactionSimplefinId(transaction, simplefinId: bankId)
                return transaction
            }
        }
        if !recorded.isEmpty { try save() }
        return recorded
    }
}
