// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Statements: their lines, and whether the book agrees with them.
extension LocalBook {
    func addStatement(_ call: AddStatement) async throws -> AddStatement.Reply {
        let (book, store) = try opened()
        try await checkReconcilable(call.accountId, in: store)
        guard !call.lines.isEmpty else { throw Self.invalid("There are no transactions in this file.") }
        // What the file holds, and not its name, tells one from another.
        let batch = Self.digest(call.file)
        let record = try record(of: book)
        let old = record.files?.first { $0.account == call.accountId }
        var source = BankRecord.Files(id: old?.id ?? ids.guid(), account: call.accountId, balance: old?.balance, balanceOn: old?.balanceOn)
        if let balance = call.balance, balance.on.rawValue >= source.balanceOn ?? "" {
            (source.balance, source.balanceOn) = (balance.amount.rawValue, balance.on.rawValue)
        }
        let rows = try call.lines.enumerated().map { index, line in
            let amount = try Money.parseHalfUp(line.amount.rawValue, fraction: 100)
            return BankRecord.Row(
                id: ids.guid(), link: source.id, bankId: "file:\(batch):\(index)", date: line.date.rawValue,
                amount: try amount.formatted(fraction: 100), payee: String(line.text.prefix(500)), status: .pending,
                batch: batch)
        }
        do {
            try books.saveStatement(call.file, named: call.fileName, of: book)
        } catch {
            throw ToolFailure(
                code: .internal, message: "The file could not be kept on this iPhone. Is there enough space?", retryable: true)
        }
        let final = source
        let new = try change(book) { $0.add(rows, of: batch, to: final) }
        return .init(new: new, known: rows.count - new)
    }

    func reconciliation(_ call: GetReconciliation) async throws -> GetReconciliation.Reply {
        let (book, store) = try opened()
        let account = try await checkReconcilable(call.accountId, in: store)
        var starting = Money.zero, last: String?, lines: [GetReconciliation.Line] = []
        for transaction in try await store.transactions() where !transaction.voided {
            let date = String(transaction.date.prefix(10))
            for split in transaction.splits where split.accountGuid == account.guid {
                if split.reconcileState == "y" {
                    starting = try Self.sum(starting, split.value)
                    if let on = split.reconcileDate?.prefix(10) { last = max(last ?? "", String(on)) }
                } else if date <= call.through.rawValue, let id = split.guid, let day = Day(date) {
                    lines.append(.init(
                        transactionId: transaction.guid, splitId: id, date: day, description: transaction.description,
                        amount: try Self.cents(split.value), cleared: split.reconcileState == "c"))
                }
            }
        }
        lines.sort { ($0.date, $0.splitId) < ($1.date, $1.splitId) }
        let files = (try? record(of: book))?.files?.first { $0.account == account.guid }
        return .init(
            currency: try await currency(of: store), creditNormal: Kind(account.accountType).isCreditNormal,
            starting: try Self.cents(starting), lastReconciled: last.flatMap(Day.init), lines: lines,
            bankBalance: files?.balance.flatMap(Amount.init), bankBalanceOn: files?.balanceOn.flatMap(Day.init))
    }

    /// Nothing is marked as reconciled unless it all adds up to the cent.
    func reconcile(_ call: Reconcile) async throws -> Reconcile.Reply {
        let store = try opened().store
        let now = try await reconciliation(.init(accountId: call.accountId, through: call.through))
        let open = Dictionary(uniqueKeysWithValues: now.lines.map { ($0.splitId, $0) })
        let chosen = Set(call.splitIds)
        guard chosen.allSatisfy({ open[$0] != nil }) else {
            throw ToolFailure(
                code: .conflict, message: "The book has changed in the meantime. Please look again.", retryable: true)
        }
        if call.finish {
            guard let ending = call.ending else { throw Self.invalid("Enter the balance of the statement.") }
            var total = try Money.parseExact(now.starting.rawValue)
            for id in chosen { total = try Self.sum(total, try Money.parseExact(open[id]?.amount.rawValue ?? "0")) }
            guard total.normalized() == (try Money.parseHalfUp(ending.rawValue, fraction: 100)).normalized() else {
                throw Self.invalid("This does not add up to the statement yet, so nothing was marked.")
            }
        }
        let sides = now.lines.compactMap { line -> (transaction: Guid, split: Guid, state: String)? in
            let isChosen = chosen.contains(line.splitId)
            let old = line.cleared ? "c" : "n"
            let new = isChosen ? (call.finish ? "y" : "c") : call.finish ? old : "n"
            return new == old ? nil : (line.transactionId, line.splitId, new)
        }
        try await saving { try await store.setReconcileStates(sides, on: call.through.rawValue) }
        return .init(changed: sides.count)
    }

    @discardableResult
    private func checkReconcilable(_ id: Guid, in store: BookStore) async throws -> SaldimaBook.Account {
        guard let account = try await store.account(id), account.accountType != "ROOT" else {
            throw ToolFailure(code: .notFound, message: "That account is no longer in your book.", retryable: false)
        }
        let kind = Kind(account.accountType)
        guard kind == .asset || kind == .liability, !account.placeholder else {
            throw Self.invalid("Only accounts that have statements can do this, such as a bank account or a card.")
        }
        guard try await store.foreignAccounts()[id] == nil else {
            throw Self.invalid("\"\(account.name)\" is in another currency. That is not possible here yet.")
        }
        return account
    }

    private static func digest(_ data: Data) -> String {
        var value: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in data { value = (value ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return "\(String(value, radix: 36))-\(data.count)"
    }
}
