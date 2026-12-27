// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Money that came in for an invoice, or went out for a bill.
public struct PaymentDetails: Sendable {
    /// What the payment's transaction is to be called, so that trying again pays once.
    public var id: Guid
    /// Never negative. The invoice or bill knows the direction.
    public var amount: Money
    public var day: String
    /// The bank account, say.
    public var account: Guid
    public var number: String
    public var memo: String
    /// The bank has seen it.
    public var isCleared: Bool
    /// The bank service's own id for it.
    public var bankId: String?
    /// It is this transaction, which is in the book already as income or an expense.
    /// Its day, its amount and its account count then.
    public var existing: Guid?

    public init(
        id: Guid, amount: Money, day: String, account: Guid, number: String = "", memo: String = "", isCleared: Bool = false,
        bankId: String? = nil, existing: Guid? = nil
    ) {
        self.id = id
        self.amount = amount
        self.day = day
        self.account = account
        self.number = number
        self.memo = memo
        self.isCleared = isCleared
        self.bankId = bankId
        self.existing = existing
    }
}

extension BookStore {
    // MARK: Cash or accrual

    /// When invoices count as income and bills as expenses. True: once they are paid.
    /// False: on their own date. Nil: nobody has said. GnuCash has no such setting, and
    /// keeps this one as it is.
    public func isCashBasis() throws -> Bool? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.isCashBasis
    }

    public func setCashBasis(_ isCash: Bool) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        document.isCashBasis = isCash
        try save()
    }

    // MARK: Paying

    /// Pays an invoice or bill, or a part of it. On the cash basis a draft is posted
    /// on the day of the payment, so that it counts only then. For a part, only that
    /// part is posted, as an invoice of its own ("1001-1"), and the draft goes down by it.
    @discardableResult
    public func settle(document guid: Guid, _ payment: PaymentDetails, holder: Guid, ids: any IDGenerator) throws -> Guid {
        try settle(documents: [guid], payment, holder: holder, ids: ids)
    }

    /// Several with one payment, in this order: each gets what is open, and the last one
    /// what is left. That is one side in the bank account and one for each of them.
    @discardableResult
    public func settle(documents guids: [Guid], _ payment: PaymentDetails, holder: Guid, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let all = try documents()
        let found = try guids.map { guid in
            guard let one = all.first(where: { $0.id == guid }) else { throw BusinessError.unknownDocument }
            return one
        }
        guard document.transaction(payment.id) == nil else { return payment.id }
        guard let first = found.first, Set(guids).count == guids.count, found.allSatisfy({ $0.kind == first.kind }) else {
            throw BusinessError.unknownDocument
        }
        var payment = payment
        if let existing = payment.existing {
            guard found.count == 1, !first.isCreditNote else { throw BusinessError.wrongAccount }
            let side = try income(existing, for: first)
            (payment.amount, payment.day, payment.account) = (side.amount, side.day, side.bank)
        }
        guard payment.amount.num > 0 else { throw BusinessError.nothingToPay }
        guard Self.isDate(payment.day) else { throw JournalError.invalidDate }
        let amounts = found.count == 1 ? [payment.amount] : try Self.spread(payment.amount, over: found)
        do {
            var targets: [(document: Guid, amount: Money)] = []
            for (one, amount) in zip(found, amounts) {
                var part = payment
                part.amount = amount
                targets.append((one.posted == nil ? try postPaidPart(of: one, part, holder: holder, in: document, ids: ids) : one.id, amount))
            }
            let transaction = if let existing = payment.existing {
                try adopt(existing, for: targets[0].document, payment, in: document)
            } else {
                try enterPayment(targets, payment, in: document, ids: ids)
            }
            try save()
            return transaction
        } catch {
            try? reload()
            throw error
        }
    }

    private static func spread(_ amount: Money, over found: [BusinessDocument]) throws -> [Money] {
        var left = amount
        let amounts = try found.map { one in
            let open = one.posted == nil ? one.total ?? .zero : one.open
            guard !one.isCreditNote, open.num > 0, left.num > 0 else { throw BusinessError.nothingToPay }
            let part = try Money.subtract(left, open).num > 0 ? open : left
            left = try Money.subtract(left, part)
            return part
        }
        guard left.num == 0 else { throw BusinessError.tooMuch }
        return amounts
    }

    private func postPaidPart(
        of found: BusinessDocument, _ payment: PaymentDetails, holder: Guid, in document: XMLBookDocument, ids: any IDGenerator
    ) throws -> Guid {
        guard document.isCashBasis == true else { throw BusinessError.notPosted }
        guard !found.lines.isEmpty else { throw BusinessError.noLines }
        guard let total = found.total, let worked = found.worked else { throw BusinessError.unknownTax }
        func turned(_ money: Money) -> Money { found.isCreditNote ? money.negated() : money }
        let whole = turned(total)
        guard whole.num > 0 else { throw BusinessError.nothingToPay }
        let left = try Money.subtract(whole, payment.amount)
        guard left.num >= 0 else { throw BusinessError.tooMuch }
        guard left.num > 0 else {
            try enter(found.id, on: payment.day, due: payment.day, account: holder, in: document, ids: ids)
            return found.id
        }
        let shares = try Self.shares(of: payment.amount, in: Self.shares(found.lines, worked).map { .init(account: $0.account, amount: turned($0.amount)) })
        let taken = Set(document.documents().filter { $0.kind == found.kind }.map(\.number))
        let number = (1...).lazy.map { "\(found.number)-\($0)" }.first { !taken.contains($0) } ?? found.number
        let words = found.isCreditNote ? say("Part of credit note \(found.number)") : found.kind == .invoice ? say("Part of invoice \(found.number)") : say("Part of bill \(found.number)")
        let one = try Money(num: found.isCreditNote ? -1 : 1, denom: 1), part = ids.guid()
        try write(
            found.kind, .init(
                partner: found.partner, number: number, opened: payment.day, reference: found.number,
                lines: shares.map {
                    .init(day: payment.day, text: words, quantity: one, price: $0.amount, account: $0.account)
                }, isCreditNote: found.isCreditNote), as: part, to: document, ids: ids)
        // The draft keeps what is left, account by account.
        document.setLines(
            found.lines + shares.map {
                .init(day: payment.day, text: say("Paid on \(payment.day)"), action: number, quantity: one, price: $0.amount.negated(), account: $0.account)
            }, of: found.id, found.kind, ids: ids)
        try enter(part, on: payment.day, due: payment.day, account: holder, in: document, ids: ids)
        return part
    }

    /// The same part for every account, those of the taxes too. What rounding leaves goes to the largest.
    static func shares(of amount: Money, in whole: [WorkedLines.Share]) throws -> [(account: Guid, amount: Money)] {
        func cents(_ money: Money) throws -> Int64 {
            guard money.denom > 0, 100 % money.denom == 0 else { throw MoneyError.overflow }
            return money.num * (100 / money.denom)
        }
        let sums = try whole.map { (account: $0.account, cents: try cents($0.amount.normalized())) }
        let whole = sums.reduce(0) { $0 + $1.cents }, wanted = try cents(amount.normalized())
        guard whole > 0 else { throw BusinessError.nothingToPay }
        var shares = try sums.map { sum in
            let (product, isTooMuch) = sum.cents.multipliedReportingOverflow(by: wanted)
            guard !isTooMuch else { throw MoneyError.overflow }
            return (account: sum.account, cents: product / whole)
        }
        if let largest = sums.indices.max(by: { sums[$0].cents < sums[$1].cents }) {
            shares[largest].cents += wanted - shares.reduce(0) { $0 + $1.cents }
        }
        return try shares.filter { $0.cents != 0 }.map { ($0.account, try Money(num: $0.cents, denom: 100)) }
    }

    /// A new transaction between the bank and what is owed.
    func enterPayment(
        _ parts: [(document: Guid, amount: Money)], _ payment: PaymentDetails, in document: XMLBookDocument, ids: any IDGenerator
    ) throws -> Guid {
        guard document.account(payment.account) != nil else { throw BusinessError.wrongAccount }
        guard document.foreignAccounts()[payment.account] == nil else { throw BusinessError.otherCurrency }
        let all = try documents(), rows = document.documents()
        var names: [String] = [], sum = Money.zero
        let sides = try parts.map { part in
            guard let found = all.first(where: { $0.id == part.document }), let holder = found.account,
                  let row = rows.first(where: { $0.guid == part.document }), let lot = row.lot else { throw BusinessError.notPosted }
            guard payment.account != holder else { throw BusinessError.wrongAccount }
            guard found.open.num != 0 else { throw BusinessError.nothingToPay }
            let isCredit = found.open.num < 0
            guard try Money.subtract(isCredit ? found.open.negated() : found.open, part.amount).num >= 0 else { throw BusinessError.tooMuch }
            // A customer's money comes in, a vendor's goes out, and a credit turns both.
            let value = (row.kind == .invoice) != isCredit ? part.amount : part.amount.negated()
            sum = try Money.add(sum, value)
            let name = document.owners(row.kind).first { $0.guid == row.owner }?.fields.name ?? ""
            if !names.contains(name) { names.append(name) }
            return (guid: ids.guid(), holder: holder, value: value.negated(), lot: lot)
        }
        let bank = ids.guid()
        document.postTransaction(
            guid: payment.id, date: payment.day, description: names.joined(separator: ", "),
            splits: [(accountGuid: payment.account, value: sum, splitGuid: bank)]
                + sides.map { (accountGuid: $0.holder, value: $0.value, splitGuid: $0.guid) })
        var memos = [bank: payment.memo]
        for side in sides { memos[side.guid] = payment.memo }
        document.setDetails(payment.id, number: payment.number, notes: nil, memos: memos)
        document.setAction("Payment", of: payment.id)
        for side in sides { document.markPayment(payment.id, side: side.guid, lot: side.lot) }
        if let bankId = payment.bankId { document.setTransactionSimplefinId(payment.id, simplefinId: bankId) }
        if payment.isCleared {
            document.setSplitReconcileState(transactionGuid: payment.id, splitGuid: bank, state: "c", reconcileDate: nil)
        }
        return payment.id
    }

    // MARK: Paid with a credit note

    /// Takes a credit note off an invoice, as far as both of them go. No money moves. On
    /// the cash basis, both are posted for that much on the same day, so nothing is earned by it.
    @discardableResult
    public func use(credit: Guid, for invoice: Guid, on day: String, as id: Guid, holder: Guid, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.transaction(id) == nil else { return id }
        guard Self.isDate(day) else { throw JournalError.invalidDate }
        let note = try self.document(credit), bill = try self.document(invoice)
        guard note.isCreditNote, !bill.isCreditNote, note.kind == bill.kind, note.partner == bill.partner else { throw BusinessError.unknownDocument }
        let left = (note.posted == nil ? note.total ?? .zero : note.open).negated(), wanted = bill.posted == nil ? bill.total ?? .zero : bill.open
        let amount = try Money.subtract(left, wanted).num > 0 ? wanted : left
        guard amount.num > 0 else { throw BusinessError.nothingToPay }
        let holder = note.account ?? bill.account ?? holder
        let details = PaymentDetails(id: id, amount: amount, day: day, account: holder)
        do {
            var ends: [(side: Guid, lot: Guid, value: Money)] = []
            for one in [note, bill] {
                let posted = one.posted == nil ? try postPaidPart(of: one, details, holder: holder, in: document, ids: ids) : one.id
                guard let row = document.documents().first(where: { $0.guid == posted }), let lot = row.lot, row.account == holder else {
                    throw BusinessError.wrongAccount
                }
                ends.append((side: ids.guid(), lot: lot, value: (one.kind == .invoice) == one.isCreditNote ? amount : amount.negated()))
            }
            document.postTransaction(
                guid: id, date: day, description: document.owners(note.kind).first { $0.guid == note.partner }?.fields.name ?? "",
                splits: ends.map { (accountGuid: holder, value: $0.value, splitGuid: $0.side) })
            let memo = say("Credit note \(note.number) for \(bill.number)")
            document.setDetails(id, number: "", notes: nil, memos: Dictionary(uniqueKeysWithValues: ends.map { ($0.side, memo) }))
            document.setAction("Lot Link", of: id)
            document.markOffset(id, ends.map { ($0.side, $0.lot) })
            try save()
            return id
        } catch {
            try? reload()
            throw error
        }
    }

    // MARK: Paid by something that is in the book already

    /// What `existing` is, if it can be the payment: money on one side, and one income
    /// or expense, or something not yet placed, on the other.
    private func income(_ existing: Guid, for found: BusinessDocument) throws -> (amount: Money, day: String, bank: Guid) {
        guard let transaction = try transactions().first(where: { $0.guid == existing }) else { throw JournalError.unknownTransaction(existing) }
        guard let sides = try paymentSides(of: transaction, for: found.kind) else { throw BusinessError.wrongAccount }
        let value = sides.bank.value
        return (value.num < 0 ? value.negated() : value, String(transaction.date.prefix(10)), sides.bank.accountGuid)
    }

    /// Nil when this cannot be a payment.
    private func paymentSides(of transaction: StoredTransaction, for kind: BusinessKind) throws -> (bank: StoredSplit, other: StoredSplit)? {
        guard let document, !transaction.voided, transaction.lots.isEmpty, transaction.splits.count == 2,
              document.readOnlyReason(of: transaction.guid) == nil else { return nil }
        let wanted = kind == .invoice ? "INCOME" : "EXPENSE", foreign = document.foreignAccounts()
        for (bank, other) in [(transaction.splits[0], transaction.splits[1]), (transaction.splits[1], transaction.splits[0])] {
            guard let here = document.account(bank.accountGuid), let there = document.account(other.accountGuid),
                  ["BANK", "CREDIT", "CASH"].contains(here.type), bank.value.num != 0, (bank.value.num > 0) == (kind == .invoice),
                  there.type == wanted || there.name.hasPrefix("Imbalance-") || there.name.hasPrefix("Orphan-"),
                  foreign[bank.accountGuid] == nil, foreign[other.accountGuid] == nil else { continue }
            return (bank, other)
        }
        return nil
    }

    public struct PossiblePayment: Equatable, Sendable {
        public let transaction: Guid
        public let day: String
        public let description: String
        public let amount: Money
        public let account: Guid
    }

    /// What is in the book as plain income or a plain expense and may be the payment of
    /// this: no more than is open, and no earlier than a week before it.
    public func possiblePayments(for guid: Guid) throws -> [PossiblePayment] {
        let found = try document(guid)
        let open = found.posted == nil ? found.total ?? .zero : found.open
        guard open.num > 0, !found.isCreditNote else { return [] }
        let first = try addDays(found.opened, -7)
        return try transactions().compactMap { transaction in
            guard transaction.date.prefix(10) >= first, let sides = try paymentSides(of: transaction, for: found.kind) else { return nil }
            let amount = sides.bank.value.num < 0 ? sides.bank.value.negated() : sides.bank.value
            guard try Money.subtract(open, amount).num >= 0 else { return nil }
            return .init(
                transaction: transaction.guid, day: String(transaction.date.prefix(10)), description: transaction.description,
                amount: amount, account: sides.bank.accountGuid)
        }
    }

    /// What it counted as is now said by the invoice, so that side becomes the payment.
    private func adopt(_ existing: Guid, for guid: Guid, _ payment: PaymentDetails, in document: XMLBookDocument) throws -> Guid {
        let found = try self.document(guid)
        guard let holder = found.account, let lot = document.documents().first(where: { $0.guid == guid })?.lot else { throw BusinessError.notPosted }
        guard let transaction = try transactions().first(where: { $0.guid == existing }),
              let other = try paymentSides(of: transaction, for: found.kind)?.other, let side = other.guid
        else { throw BusinessError.wrongAccount }
        guard found.open.num > 0 else { throw BusinessError.nothingToPay }
        guard try Money.subtract(found.open, payment.amount).num >= 0 else { throw BusinessError.tooMuch }
        document.changeTransaction(
            existing, date: transaction.date, description: transaction.description,
            splits: [SplitChange(guid: side, accountGuid: holder, value: other.value, memo: nil)])
        document.markPayment(existing, side: side, lot: lot)
        return existing
    }

    // MARK: Taking a payment back

    public enum TakenBack: Equatable, Sendable {
        /// Its transaction is gone.
        case deleted
        /// It stays, as the income or expense that the invoice or bill is for.
        case kept
    }

    /// The invoice is open again. On the cash basis it is a draft again too, and counts
    /// as nothing. A transaction that was in the book before, or that a bank statement
    /// was reconciled with, stays in the book.
    @discardableResult
    public func takeBack(payment id: Guid, ids: any IDGenerator) throws -> TakenBack {
        guard let document else { throw BookStoreError.cannotOpen }
        let all = try documents(), rows = document.documents()
        // One payment can be for several.
        let paid = all.filter { $0.payments.contains { $0.id == id } }
        guard !paid.isEmpty, let transaction = try transactions().first(where: { $0.guid == id }) else { throw BusinessError.unknownDocument }
        let isCash = document.isCashBasis == true
        let parts = try paid.map { found in
            guard let row = rows.first(where: { $0.guid == found.id }) else { throw BusinessError.unknownDocument }
            let parent = all.first { Self.isPart(found, of: $0) }
            // The rest of it was settled on top of this.
            guard parent == nil || parent?.posted == nil else { throw BusinessError.paidLater }
            return (found: found, row: row, parent: parent)
        }
        let holders = Set(paid.compactMap(\.account)), sides = document.sides(of: id)
        let isKept = sides.contains { !holders.contains($0.account) && ($0.action != "Payment" || $0.state == "y") }
        do {
            if isKept {
                var changes: [SplitChange] = []
                for (found, row, _) in parts {
                    guard let side = sides.first(where: { $0.lot != nil && $0.lot == row.lot }),
                          let split = transaction.splits.first(where: { $0.guid == side.guid }),
                          let category = Self.mainAccount(found.lines) else { throw BusinessError.wrongAccount }
                    document.unmarkPayment(id, side: side.guid)
                    changes.append(SplitChange(guid: side.guid, accountGuid: category, value: split.value, memo: nil))
                }
                document.changeTransaction(id, date: transaction.date, description: transaction.description, splits: changes)
            } else {
                document.deleteTransaction(id)
            }
            for (found, row, parent) in parts where isCash || parent != nil {
                guard found.payments.count == 1 else { continue }
                document.unpost(row)
                if let parent {
                    document.deleteDocument(found.id)
                    document.setLines(parent.lines.filter { $0.action != found.number || $0.price.num > 0 }, of: parent.id, parent.kind, ids: ids)
                }
            }
            try save()
        } catch {
            try? reload()
            throw error
        }
        return isKept ? .kept : .deleted
    }

    /// Whether `part` was split off `whole` when a part of it was paid.
    public static func isPart(_ part: BusinessDocument, of whole: BusinessDocument) -> Bool {
        part.kind == whole.kind && part.partner == whole.partner && part.id != whole.id && part.posted != nil
            && whole.lines.contains { $0.action == part.number && $0.price.num < 0 }
    }

    private static func mainAccount(_ lines: [DocumentLine]) -> Guid? {
        lines.filter { $0.account != nil }.max { one, other in
            ((try? Money.subtract(one.amount(), other.amount()))?.num ?? 0) < 0
        }?.account
    }
}
