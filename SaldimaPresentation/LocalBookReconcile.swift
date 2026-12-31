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
        guard !call.lines.isEmpty || call.opening != nil else { throw Self.invalid(say("There are no transactions in this file.")) }
        // What the file holds, and not its name, tells one from another.
        let batch = Self.digest(call.file)
        let record = try record(of: book)
        let old = record.files?.first { $0.account == call.accountId }
        var source = BankRecord.Files(id: old?.id ?? ids.guid(), account: call.accountId, balance: old?.balance, balanceOn: old?.balanceOn,
            statements: old?.statements)
        if let balance = call.balance, balance.on.rawValue >= source.balanceOn ?? "" {
            (source.balance, source.balanceOn) = (balance.amount.rawValue, balance.on.rawValue)
        }
        let unit = try await currency(of: call.accountId, in: store)
        let rows = try call.lines.enumerated().map { index, line in
            let amount = try Money.parse(line.amount.rawValue, in: unit)
            return BankRecord.Row(
                id: ids.guid(), link: source.id, bankId: "file:\(batch):\(index)", date: line.date.rawValue,
                amount: try amount.written(), payee: String(line.text.prefix(500)), status: .pending,
                batch: batch)
        }
        do {
            try books.saveStatement(call.file, named: call.fileName, of: book)
        } catch {
            throw ToolFailure(
                code: .internal, message: say("The file could not be kept on this iPhone. Is there enough space?"), retryable: true)
        }
        let days = call.lines.map(\.date), final = source
        let from = [call.opening?.on, days.min()].compactMap(\.self).min(), through = [call.balance?.on, days.max()].compactMap(\.self).max()
        let statement = BankRecord.Statement(
            batch: batch, name: call.fileName, from: (from ?? through)?.rawValue ?? "", through: (through ?? from)?.rawValue ?? "",
            opening: call.opening?.amount.rawValue, closing: call.balance?.amount.rawValue, lines: [])
        let new = try change(book) { $0.add(rows, of: statement, to: final) }
        return .init(new: new, known: rows.count - new)
    }

    func reconciliation(_ call: GetReconciliation) async throws -> GetReconciliation.Reply {
        let (book, store) = try opened()
        let foreign = try await store.foreignAccounts()
        let account = try await checkReconcilable(call.accountId, in: store)
        // Only what is counted in the same can be on one statement.
        let below = Self.flat(account.children).map(\.account.guid).filter { foreign[$0]?.code == foreign[account.guid]?.code }
        let kept = try await store.reconcilesInside(account.guid), isInside = call.inside ?? kept ?? account.placeholder
        let accounts = Set([account.guid] + (isInside ? below : [])), there = foreign[account.guid]
        var starting = Money.zero, last: String?, lines: [GetReconciliation.Line] = []
        for transaction in try await store.transactions() where !transaction.voided {
            let date = String(transaction.date.prefix(10))
            for split in transaction.splits where accounts.contains(split.accountGuid) {
                if split.reconcileState == "y" {
                    starting = try Self.sum(starting, split.quantity ?? split.value)
                    if let on = split.reconcileDate?.prefix(10) { last = max(last ?? "", String(on)) }
                } else if date <= call.through.rawValue, let id = split.guid, let day = Day(date) {
                    lines.append(.init(
                        transactionId: transaction.guid, splitId: id, date: day, description: transaction.description,
                        amount: try Self.text(split.quantity ?? split.value, in: there), cleared: split.reconcileState == "c"))
                }
            }
        }
        lines.sort { ($0.date, $0.splitId) < ($1.date, $1.splitId) }
        // What the bank says is about its own account alone.
        let files = isInside && !below.isEmpty ? nil : (try? record(of: book))?.files?.first { $0.account == account.guid }
        return .init(
            currency: try await currency(of: account.guid, in: store), creditNormal: Kind(account.accountType).isCreditNormal,
            starting: try Self.text(starting, in: there), lastReconciled: last.flatMap(Day.init), lines: lines,
            bankBalance: files?.balance.flatMap(Amount.init), bankBalanceOn: files?.balanceOn.flatMap(Day.init), inside: below.isEmpty ? nil : isInside)
    }

    /// Nothing is marked as reconciled unless it all adds up to the cent.
    func reconcile(_ call: Reconcile) async throws -> Reconcile.Reply {
        let store = try opened().store
        let now = try await reconciliation(.init(accountId: call.accountId, through: call.through, inside: call.inside))
        let open = Dictionary(uniqueKeysWithValues: now.lines.map { ($0.splitId, $0) })
        let chosen = Set(call.splitIds)
        guard chosen.allSatisfy({ open[$0] != nil }) else {
            throw ToolFailure(
                code: .conflict, message: say("The book has changed in the meantime. Please look again."), retryable: true)
        }
        if call.finish {
            guard let ending = call.ending else { throw Self.invalid(say("Enter the balance of the statement.")) }
            var total = try Money.parseExact(now.starting.rawValue)
            for id in chosen { total = try Self.sum(total, try Money.parseExact(open[id]?.amount.rawValue ?? "0")) }
            let isShares = try await store.foreignAccounts()[call.accountId]?.isCurrency == false
            let wanted = isShares ? try Money.parseExact(ending.rawValue) : try Money.parse(ending.rawValue, in: now.currency)
            guard total.normalized() == wanted.normalized() else {
                throw Self.invalid(say("This does not add up to the statement yet, so nothing was marked."))
            }
        }
        let sides = now.lines.compactMap { line -> (transaction: Guid, split: Guid, state: String)? in
            let isChosen = chosen.contains(line.splitId)
            let old = line.cleared ? "c" : "n"
            let new = isChosen ? (call.finish ? "y" : "c") : call.finish ? old : "n"
            return new == old ? nil : (line.transactionId, line.splitId, new)
        }
        try await saving { try await store.setReconcileStates(sides, on: call.through.rawValue, of: call.accountId, inside: now.inside) }
        return .init(changed: sides.count)
    }

    @discardableResult
    private func checkReconcilable(_ id: Guid, in store: BookStore) async throws -> SaldimaBook.Account {
        guard let account = Self.flat(try await store.accounts()).first(where: { $0.account.guid == id })?.account, account.accountType != "ROOT" else {
            throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
        }
        let kind = Kind(account.accountType)
        guard kind == .asset || kind == .liability, !account.placeholder || !account.children.isEmpty else {
            throw Self.invalid(say("Only accounts that have statements can do this, such as a bank account or a card."))
        }
        return account
    }

    private func currency(of account: Guid, in store: BookStore) async throws -> String {
        if let there = try await store.foreignAccounts()[account]?.code { return there }
        return try await currency(of: store)
    }

    // MARK: One statement after the other

    func listStatements() async throws -> ListStatements.Reply {
        let (book, store) = try opened()
        let record = try record(of: book)
        let accounts = Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account.name) })
        let transactions = Dictionary(try await store.transactions().map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = Dictionary(uniqueKeysWithValues: record.rows.map { ($0.id, $0) })
        let found = (record.files ?? []).flatMap { file in
            (file.statements ?? []).compactMap { one -> ListStatements.Statement? in
                guard let name = accounts[file.account], let from = Day(one.from), let through = Day(one.through) else { return nil }
                let lines = one.lines.compactMap { rows[$0] }
                return .init(
                    id: one.batch, accountId: file.account, accountName: name, name: one.name, from: from, through: through,
                    opening: one.opening.flatMap(Amount.init), closing: one.closing.flatMap(Amount.init), lines: one.lines,
                    waiting: lines.count { $0.status == .pending },
                    isReconciled: lines.count == one.lines.count && lines.allSatisfy { row in
                        guard let transaction = row.transaction.flatMap({ transactions[$0] }) else { return false }
                        return transaction.splits.contains { $0.accountGuid == file.account && $0.reconcileState == "y" }
                    })
            }
        }
        return .init(statements: found.sorted { ($0.through, $0.from, $0.id) < ($1.through, $1.from, $1.id) }, undoTo: books.setAsideAt(book))
    }

    func finishStatement(_ id: String) async throws -> FinishStatement.Reply {
        let (book, store) = try opened()
        guard let one = try await listStatements().statements.first(where: { $0.id == id }) else {
            throw ToolFailure(code: .notFound, message: say("That statement is no longer here."), retryable: false)
        }
        if one.isReconciled { return .init(reconciled: 0) }
        guard let closing = one.closing else {
            throw Self.invalid(say("This file does not say what was in the account, so it cannot be reconciled by itself. Use Reconcile in the account."))
        }
        guard one.waiting == 0 else { throw Self.invalid(say("Some of its transactions still need a decision.")) }
        try await checkReconcilable(one.accountId, in: store)
        let wanted = Set(one.lines)
        let own = Set(try record(of: book).rows.filter { wanted.contains($0.id) }.compactMap(\.transaction))
        var starting = Money.zero, total = Money.zero, sides: [(transaction: Guid, split: Guid, state: String)] = []
        for transaction in try await store.transactions() where !transaction.voided {
            for split in transaction.splits where split.accountGuid == one.accountId {
                if split.reconcileState == "y" {
                    starting = try Self.sum(starting, split.quantity ?? split.value)
                } else if own.contains(transaction.guid), let id = split.guid {
                    total = try Self.sum(total, split.quantity ?? split.value)
                    sides.append((transaction.guid, id, "y"))
                }
            }
        }
        let end = try Self.sum(starting, total)
        guard end.normalized() == (try Money.parseExact(closing.rawValue)).normalized() else {
            let have = try Self.cents(starting), then = try Self.cents(end)
            throw Self.invalid(one.opening.map { $0 != have } ?? true
                ? (one.opening.map { opening in
                    say("The reconciled balance in your book is \(have.rawValue), but this statement opens with \(opening.rawValue). Reconcile what came before it first.")
                } ?? say("The reconciled balance in your book is \(have.rawValue). Reconcile what came before it first."))
                : say("With its transactions the account has \(then.rawValue), but the statement says \(closing.rawValue). Nothing was marked."))
        }
        let day = one.through.rawValue
        try await saving { [sides] in try await store.setReconcileStates(sides, on: day) }
        return .init(reconciled: sides.count)
    }

    func setAside(goBack: Bool) throws -> SetAside.Reply {
        let book = try opened().id
        do {
            guard goBack else {
                try books.setAside(book)
                return .init()
            }
            guard let old = try books.aside(book) else { throw Self.invalid(say("There is nothing to go back to.")) }
            try replaceBook(with: old.file)
            try books.saveBank(old.bank ?? JSONEncoder().encode(BankRecord()), of: book)
            books.dropAside(book)
            return .init()
        } catch let failure as ToolFailure {
            throw failure
        } catch {
            throw ToolFailure(code: .internal, message: say("That did not work. Is there enough space on this iPhone?"), retryable: true)
        }
    }

    static func digest(_ data: Data) -> String {
        var value: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in data { value = (value ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return "\(String(value, radix: 36))-\(data.count)"
    }
}
