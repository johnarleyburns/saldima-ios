// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What was decided about one bank transaction.
public enum BankEntry: Equatable, Sendable {
    /// A new transaction. `amount` is what the bank account gets; the other
    /// account gets the opposite. Without `bankId` it did not come from a bank.
    /// `currency` is the bank account's, where that is not the book's own, and `quantity` what the other one gets
    /// in its own currency, where that is not the bank account's.
    case add(bankId: String?, date: String, description: String, account: Guid, other: Guid, amount: Money, currency: String? = nil, quantity: Money? = nil)
    /// It is this one, which is in the book already. Without `bankId` nothing is
    /// written about where it came from. `account` is the one that the bank keeps.
    case match(bankId: String?, transaction: Guid, account: Guid? = nil)
}

extension BookStore {
    /// Records all of them with one save, and returns their transactions in order.
    /// If the save fails, close this store: it is ahead of the file.
    /// `fromBank` marks the bank's side as cleared.
    public func record(_ entries: [BankEntry], ids: any IDGenerator, fromBank: Bool = true) throws -> [Guid] {
        guard let document else { throw BookStoreError.cannotOpen }
        let accounts = Set(document.accounts().map(\.guid))
        // Everything is checked before anything changes.
        for entry in entries {
            switch entry {
            case .add(_, _, _, let account, let other, _, _, _):
                for id in [account, other] where !accounts.contains(id) { throw JournalError.unknownAccount(id) }
            case .match(_, let transaction, _):
                guard document.transaction(transaction) != nil else {
                    throw JournalError.unknownTransaction(transaction)
                }
            }
        }
        let recorded = entries.map { entry in
            switch entry {
            case .add(let bankId, let date, let description, let account, let other, let amount, let currency, let quantity):
                let guid = ids.guid(), side = ids.guid(), otherSide = ids.guid()
                document.postTransaction(
                    guid: guid, date: date, description: description,
                    splits: [
                        (accountGuid: account, value: amount, splitGuid: side),
                        (accountGuid: other, value: amount.negated(), splitGuid: otherSide),
                    ],
                    currency: currency, quantities: quantity.map { [otherSide: $0] } ?? [:])
                if let bankId { document.setTransactionSimplefinId(guid, simplefinId: bankId) }
                if fromBank { clear(guid, in: account, document) }
                return guid
            case .match(let bankId, let transaction, let account):
                if let bankId { document.setTransactionSimplefinId(transaction, simplefinId: bankId) }
                if fromBank, let account { clear(transaction, in: account, document) }
                return transaction
            }
        }
        if !recorded.isEmpty { try save() }
        return recorded
    }

    /// The bank has seen it, which is what "cleared" means in GnuCash. A side that
    /// was reconciled stays so.
    private func clear(_ transaction: Guid, in account: Guid, _ document: XMLBookDocument) {
        for split in document.transaction(transaction)?.splits ?? [] where split.accountGuid == account && split.reconcileState == "n" {
            guard let id = split.guid else { continue }
            document.setSplitReconcileState(transactionGuid: transaction, splitGuid: id, state: "c", reconcileDate: nil)
        }
    }

    /// Marks many sides with one save. `day` goes with "y" only.
    public func setReconcileStates(
        _ sides: [(transaction: Guid, split: Guid, state: String)], on day: String, of account: Guid? = nil, inside: Bool? = nil
    ) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        for side in sides {
            guard let found = document.transaction(side.transaction) else { throw JournalError.unknownTransaction(side.transaction) }
            guard found.splits.contains(where: { $0.guid == side.split }) else { throw JournalError.unknownSplit(side.split) }
        }
        for side in sides {
            document.setSplitReconcileState(
                transactionGuid: side.transaction, splitGuid: side.split, state: side.state,
                reconcileDate: side.state == "y" ? "\(day) 10:59:00 +0000" : nil)
        }
        let isNew = account.map { inside != nil && document.reconcilesInside($0) != inside } ?? false
        if isNew, let account, let inside { document.setReconcilesInside(account, inside) }
        if !sides.isEmpty || isNew { try save() }
    }
}
