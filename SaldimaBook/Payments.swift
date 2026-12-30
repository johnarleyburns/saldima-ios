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
    /// What went into that account or out of it, when it is in another currency than the invoice. Nil for what the amount is worth that day.
    public var paid: Money?
    public var number: String
    public var memo: String
    /// The bank has seen it.
    public var isCleared: Bool
    /// The bank service's own id for it.
    public var bankId: String?
    /// It is this transaction, which is in the book already as income or an expense.
    /// Its day, its amount and its account count then.
    public var existing: Guid?
    /// What is more than is open stays with the customer or vendor, for the next one.
    /// Otherwise it is refused.
    public var keepsRest: Bool

    public init(
        id: Guid, amount: Money, day: String, account: Guid, number: String = "", memo: String = "", isCleared: Bool = false,
        bankId: String? = nil, existing: Guid? = nil, keepsRest: Bool = false, paid: Money? = nil
    ) {
        self.paid = paid
        self.keepsRest = keepsRest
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
        guard found.allSatisfy({ $0.currency == first.currency }) else { throw BusinessError.otherCurrency }
        var payment = payment
        if let existing = payment.existing {
            guard found.count == 1, !first.isCreditNote else { throw BusinessError.wrongAccount }
            let side = try income(existing, for: first)
            (payment.amount, payment.day, payment.account) = (side.amount, side.day, side.bank)
        }
        guard payment.amount.num > 0 else { throw BusinessError.nothingToPay }
        guard Self.isDate(payment.day) else { throw JournalError.invalidDate }
        var placed = payment.amount
        if payment.keepsRest, payment.existing == nil, found.allSatisfy({ !$0.isCreditNote && $0.partner == first.partner }) {
            let open = try found.reduce(Money.zero) { try Money.add($0, $1.toPay) }
            if try Money.subtract(placed, open).num > 0 { placed = open }
        }
        let rest = try Money.subtract(payment.amount, placed)
        let amounts = found.count == 1 ? [placed] : try Self.spread(placed, over: found)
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
                try enterPayment(targets, payment, rest: rest, in: document, ids: ids)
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
            let open = one.toPay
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
        guard found.total != nil, let worked = found.worked else { throw BusinessError.unknownTax }
        func turned(_ money: Money) -> Money { found.isCreditNote ? money.negated() : money }
        let whole = turned(found.toPay)
        guard whole.num > 0 else { throw BusinessError.nothingToPay }
        let left = try Money.subtract(whole, payment.amount)
        guard left.num >= 0 else { throw BusinessError.tooMuch }
        guard left.num > 0 else {
            try enter(found.id, on: payment.day, due: payment.day, account: holder, in: document, ids: ids)
            return found.id
        }
        guard found.card.num == 0 else { throw BusinessError.partlyByCard }
        let shares = try Self.shares(of: payment.amount, in: Self.shares(found.lines, worked).map { .init(account: $0.account, amount: turned($0.amount)) }, coins: Money.coins(of: found.currency))
        let taken = Set(document.documents().filter { $0.kind == found.kind }.map(\.number))
        let number = (1...).lazy.map { "\(found.number)-\($0)" }.first { !taken.contains($0) } ?? found.number
        let words = found.isCreditNote ? say("Part of credit note \(found.number)") : found.kind.pick(
            say("Part of invoice \(found.number)"), say("Part of bill \(found.number)"), say("Part of expense voucher \(found.number)"))
        let one = try Money(num: found.isCreditNote ? -1 : 1, denom: 1), part = ids.guid()
        try write(
            found.kind, .init(
                partner: found.partner, number: number, opened: payment.day, reference: found.number,
                lines: shares.map {
                    .init(day: payment.day, text: words, quantity: one, price: $0.amount, account: $0.account)
                }, isCreditNote: found.isCreditNote, job: .some(found.job)), in: found.currency, as: part, to: document, ids: ids)
        // The draft keeps what is left, account by account.
        document.setLines(
            found.lines + shares.map {
                .init(day: payment.day, text: say("Paid on \(payment.day)"), action: number, quantity: one, price: $0.amount.negated(), account: $0.account)
            }, of: found.id, found.kind, ids: ids)
        try enter(part, on: payment.day, due: payment.day, account: holder, in: document, ids: ids)
        return part
    }

    /// The same part for every account, those of the taxes too. What rounding leaves goes to the largest.
    static func shares(of amount: Money, in whole: [WorkedLines.Share], coins: Int64 = 100) throws -> [(account: Guid, amount: Money)] {
        func cents(_ money: Money) throws -> Int64 {
            guard money.denom > 0, coins % money.denom == 0 else { throw MoneyError.overflow }
            return money.num * (coins / money.denom)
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
        return try shares.filter { $0.cents != 0 }.map { ($0.account, try Money(num: $0.cents, denom: coins)) }
    }

    /// A new transaction between the bank and what is owed.
    func enterPayment(
        _ parts: [(document: Guid, amount: Money)], _ payment: PaymentDetails, rest: Money = .zero, in document: XMLBookDocument, ids: any IDGenerator
    ) throws -> Guid {
        guard document.account(payment.account) != nil else { throw BusinessError.wrongAccount }
        let foreign = document.foreignAccounts(), own = document.currency()?.code ?? "USD"
        guard foreign[payment.account]?.isCurrency != false else { throw BusinessError.wrongAccount }
        let all = try documents(), rows = document.documents()
        var names: [String] = [], sum = Money.zero
        var sides = try parts.map { part in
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
        if rest.num > 0, let first = parts.first, let found = all.first(where: { $0.id == first.document }), let holder = found.account {
            let lot = ids.guid(), value = found.kind == .invoice ? rest : rest.negated()
            document.addAheadLot(lot, found.kind, partner: found.partner, account: holder)
            sum = try Money.add(sum, value)
            sides.append((guid: ids.guid(), holder: holder, value: value.negated(), lot: lot))
        }
        let bank = ids.guid(), unit = foreign[payment.account]?.code ?? own
        let owed = sides.first.map { foreign[$0.holder]?.code ?? own } ?? own
        var quantities: [Guid: Money] = [:]
        if unit != owed {
            // All of it is written in the bank account's currency, and what was owed goes down in its own.
            let size = sum.num < 0 ? sum.negated() : sum
            let isTurned = sum.num < 0
            guard let paid = try payment.paid ?? currencyTable().worth(of: size, in: owed, as: unit, on: payment.day) else { throw BusinessError.noPrice(of: owed, in: unit) }
            guard paid.num > 0, let rate = Rate(size)?.inverse.flatMap({ inverse in Rate(paid)?.times(inverse) }) else { throw BusinessError.nothingToPay }
            var left = isTurned ? paid : paid.negated()
            for index in sides.indices {
                quantities[sides[index].guid] = sides[index].value
                let value = index == sides.count - 1 ? left : try rate.of(sides[index].value, coins: Money.coins(of: unit))
                left = try Money.subtract(left, value)
                sides[index].value = value
            }
            sum = isTurned ? paid.negated() : paid
            // So much of the book's own currency for one of the other, as GnuCash keeps it.
            let isOwn = owed == own, kept = isOwn ? rate.inverse : rate
            if let kept, let num = Int64(exactly: kept.num), let denom = Int64(exactly: kept.denom) {
                func ref(_ code: String) -> CommodityRef { .init(space: "CURRENCY", id: code) }
                note([.init(commodity: ref(isOwn ? unit : owed), currency: ref(isOwn ? owed : unit), date: payment.day, type: "transaction", value: try Money(num: num, denom: denom))], ids, in: document)
            }
        }
        document.postTransaction(
            guid: payment.id, date: payment.day, description: names.joined(separator: ", "),
            splits: [(accountGuid: payment.account, value: sum, splitGuid: bank)]
                + sides.map { (accountGuid: $0.holder, value: $0.value, splitGuid: $0.guid) }, currency: unit == own ? nil : unit, quantities: quantities)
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

    // MARK: Paid ahead

    /// What customers paid beyond their invoices, or what was paid ahead to vendors.
    public struct Ahead: Equatable, Sendable {
        public let partner: Guid
        public let kind: BusinessKind
        public let amount: Money
        public let currency: String
    }

    private struct AheadPart {
        let transaction: Guid
        let lot: Guid
        let account: Guid
        let partner: Guid
        let day: String
        /// As it is in the account: negative for a customer.
        let value: Money
    }

    private func aheadParts() throws -> [AheadPart] {
        guard let document else { throw BookStoreError.cannotOpen }
        let lots = document.aheadLots()
        guard !lots.isEmpty else { return [] }
        return try transactions().flatMap { transaction in
            transaction.lots.compactMap { lot, value -> AheadPart? in
                guard value.num != 0, let owner = lots[lot] else { return nil }
                return .init(
                    transaction: transaction.guid, lot: lot, account: owner.account, partner: owner.partner, day: transaction.date, value: value)
            }
        }.sorted { ($0.day, $0.transaction.rawValue, $0.lot.rawValue) < ($1.day, $1.transaction.rawValue, $1.lot.rawValue) }
    }

    /// Each payment of this customer or vendor, or the part of it, that is for no invoice yet.
    func paidAhead(by partner: Guid) throws -> [(transaction: Guid, account: Guid, day: String, amount: Money, currency: String)] {
        guard let document else { throw BookStoreError.cannotOpen }
        let isCustomer = document.owners(.invoice).contains { $0.guid == partner }
        let foreign = document.foreignAccounts(), own = document.currency()?.code ?? "USD"
        return try aheadParts().filter { $0.partner == partner }.map {
            ($0.transaction, $0.account, $0.day, isCustomer ? $0.value.negated() : $0.value, foreign[$0.account]?.code ?? own)
        }
    }

    public func ahead() throws -> [Ahead] {
        guard let document else { throw BookStoreError.cannotOpen }
        let foreign = document.foreignAccounts(), own = document.currency()?.code ?? "USD"
        var sums: [Guid: [String: Money]] = [:]
        for part in try aheadParts() {
            let code = foreign[part.account]?.code ?? own
            sums[part.partner, default: [:]][code] = try Money.add(sums[part.partner]?[code] ?? .zero, part.value)
        }
        return BusinessKind.allCases.flatMap { kind in
            document.owners(kind).flatMap { owner in
                (sums[owner.guid] ?? [:]).sorted { $0.key < $1.key }.compactMap { code, sum in
                    let amount = kind == .invoice ? sum.negated() : sum
                    return amount.num > 0 ? Ahead(partner: owner.guid, kind: kind, amount: amount.normalized(), currency: code) : nil
                }
            }
        }
    }

    /// Pays an invoice with what its customer paid ahead, the oldest money first. No
    /// transaction is added: a part of the old payment now belongs to this invoice.
    public func useAhead(for guid: Guid, on day: String, ids: any IDGenerator) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard Self.isDate(day) else { throw JournalError.invalidDate }
        let found = try self.document(guid)
        guard !found.isCreditNote else { throw BusinessError.unknownDocument }
        // Money of one account can only pay what is in the same one.
        let foreign = document.foreignAccounts(), own = document.currency()?.code ?? "USD"
        let parts = try aheadParts().filter { (foreign[$0.account]?.code ?? own) == found.currency && ($0.value.num < 0) == (found.kind == .invoice) && $0.partner == found.partner && (found.account ?? $0.account) == $0.account }
        guard let holder = found.account ?? parts.first?.account else { throw BusinessError.nothingToPay }
        let here = parts.filter { $0.account == holder }
        func size(_ money: Money) -> Money { money.num < 0 ? money.negated() : money }
        let have = try here.reduce(Money.zero) { try Money.add($0, size($1.value)) }, open = found.toPay
        var left = try Money.subtract(have, open).num > 0 ? open : have
        guard left.num > 0 else { throw BusinessError.nothingToPay }
        do {
            let target = found.posted == nil
                ? try postPaidPart(of: found, .init(id: ids.guid(), amount: left, day: day, account: holder), holder: holder, in: document, ids: ids) : guid
            guard let lot = document.documents().first(where: { $0.guid == target })?.lot else { throw BusinessError.notPosted }
            for part in here where left.num > 0 {
                let piece = try Money.subtract(size(part.value), left).num > 0 ? left : size(part.value)
                document.moveAhead(part.transaction, from: part.lot, part.value.num < 0 ? piece.negated() : piece, to: lot, newSide: ids.guid())
                left = try Money.subtract(left, piece)
            }
            document.dropEmptyAheadLots(Set(try aheadParts().map(\.lot)))
            try save()
        } catch {
            try? reload()
            throw error
        }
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
        guard note.currency == bill.currency else { throw BusinessError.otherCurrency }
        let left = note.toPay.negated(), wanted = bill.toPay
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
                splits: ends.map { (accountGuid: holder, value: $0.value, splitGuid: $0.side) },
                currency: note.currency == document.currency()?.code ? nil : note.currency)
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
        guard let sides = try paymentSides(of: transaction, for: found) else { throw BusinessError.wrongAccount }
        let value = sides.bank.value
        return (value.num < 0 ? value.negated() : value, String(transaction.date.prefix(10)), sides.bank.accountGuid)
    }

    /// Nil when this cannot be a payment.
    private func paymentSides(of transaction: StoredTransaction, for found: BusinessDocument) throws -> (bank: StoredSplit, other: StoredSplit)? {
        guard let document, !transaction.voided, transaction.lots.isEmpty, transaction.splits.count == 2,
              document.readOnlyReason(of: transaction.guid) == nil else { return nil }
        let kind = found.kind, wanted = kind == .invoice ? "INCOME" : "EXPENSE", foreign = document.foreignAccounts(), own = document.currency()?.code ?? "USD"
        // Its values have to be in the currency of the invoice.
        guard (document.currency(of: transaction.guid) ?? own) == found.currency else { return nil }
        for (bank, other) in [(transaction.splits[0], transaction.splits[1]), (transaction.splits[1], transaction.splits[0])] {
            guard let here = document.account(bank.accountGuid), let there = document.account(other.accountGuid),
                  ["BANK", "CREDIT", "CASH"].contains(here.type), bank.value.num != 0, (bank.value.num > 0) == (kind == .invoice),
                  there.type == wanted || there.name.hasPrefix("Imbalance-") || there.name.hasPrefix("Orphan-"),
                  (foreign[bank.accountGuid]?.code ?? own) == found.currency, foreign[other.accountGuid]?.isCurrency != false else { continue }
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
        let open = found.toPay
        guard open.num > 0, !found.isCreditNote else { return [] }
        let first = try addDays(found.opened, -7)
        return try transactions().compactMap { transaction in
            guard transaction.date.prefix(10) >= first, let sides = try paymentSides(of: transaction, for: found) else { return nil }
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
              let other = try paymentSides(of: transaction, for: found)?.other, let side = other.guid
        else { throw BusinessError.wrongAccount }
        guard found.open.num > 0 else { throw BusinessError.nothingToPay }
        guard try Money.subtract(found.open, payment.amount).num >= 0 else { throw BusinessError.tooMuch }
        document.changeTransaction(
            existing, date: transaction.date, description: transaction.description,
            splits: [SplitChange(guid: side, accountGuid: holder, value: other.value, memo: nil, quantity: other.value)])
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
                let foreign = document.foreignAccounts(), own = document.currency()?.code ?? "USD", code = document.currency(of: id) ?? own
                let table = try currencyTable(), day = String(transaction.date.prefix(10))
                /// What the account that it goes back to gets.
                func worth(_ value: Money, in account: Guid) throws -> Money {
                    let unit = foreign[account]?.code ?? own
                    guard let worth = unit == code ? value : try table.worth(of: value, in: code, as: unit, on: day) else { throw BusinessError.noPrice(of: code, in: unit) }
                    return worth
                }
                for (found, row, _) in parts {
                    guard let side = sides.first(where: { $0.lot != nil && $0.lot == row.lot }),
                          let split = transaction.splits.first(where: { $0.guid == side.guid }),
                          let category = Self.mainAccount(found.lines) else { throw BusinessError.wrongAccount }
                    document.unmarkPayment(id, side: side.guid)
                    changes.append(SplitChange(guid: side.guid, accountGuid: category, value: split.value, memo: nil, quantity: try worth(split.value, in: category)))
                }
                // What was paid ahead goes to the same place.
                let known = Set(changes.map(\.guid))
                if let category = changes.first?.accountGuid {
                    for side in sides where side.lot != nil && !known.contains(side.guid) {
                        guard let split = transaction.splits.first(where: { $0.guid == side.guid }) else { continue }
                        document.unmarkPayment(id, side: side.guid)
                        changes.append(SplitChange(guid: side.guid, accountGuid: category, value: split.value, memo: nil, quantity: try worth(split.value, in: category)))
                    }
                }
                document.changeTransaction(id, date: transaction.date, description: transaction.description, splits: changes)
            } else {
                document.deleteTransaction(id)
            }
            document.dropEmptyAheadLots(Set(try aheadParts().map(\.lot)))
            for (found, row, parent) in parts where isCash || parent != nil {
                guard found.payments.count == 1 else { continue }
                try checkCard(found, in: document)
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
