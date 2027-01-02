// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

extension BusinessKind {
    var counter: String { pick("gncInvoice", "gncBill", "gncExpVoucher") }
    var partnerCounter: String { pick("gncCustomer", "gncVendor", "gncEmployee") }
}

/// What only some customers and vendors have.
public struct PartnerExtras: Equatable, Sendable {
    public var fax = ""
    /// Where a customer's goods go to.
    public var shipName = ""
    public var shipAddress: [String] = []
    /// In percent, for each new line of an invoice.
    public var discount = Money.zero
    /// GnuCash keeps it to be looked up, and stops nothing.
    public var credit = Money.zero
    /// For new lines.
    public var tax: Guid?
    public var includesTax = false
    /// None at all, whatever the book says for the others.
    public var isUntaxed = false

    public init() {}
}

/// What a person can say about a customer, a vendor or an employee.
public struct PartnerFields: Equatable, Sendable {
    public var name: String
    public var contact: String
    /// Up to four lines.
    public var address: [String]
    public var phone: String
    public var email: String
    public var notes: String
    public var isActive: Bool
    /// The card of the business that an employee has.
    public var card: Guid?
    /// Nil leaves all of it as it is.
    public var extras: PartnerExtras?
    /// What an hour of an employee costs, and how many hours a day has. Nil leaves them as they are.
    public var rate: Money?
    public var hours: Money?

    public init(
        name: String, contact: String = "", address: [String] = [], phone: String = "", email: String = "", notes: String = "",
        isActive: Bool = true, card: Guid? = nil, extras: PartnerExtras? = nil, rate: Money? = nil, hours: Money? = nil
    ) {
        (self.card, self.extras, self.rate, self.hours) = (card, extras, rate, hours)
        self.name = name
        self.contact = contact
        self.address = address
        self.phone = phone
        self.email = email
        self.notes = notes
        self.isActive = isActive
    }
}

public struct Partner: Equatable, Identifiable, Sendable {
    public let id: Guid
    /// A customer gets invoices, a vendor sends bills, an employee has vouchers.
    public let kind: BusinessKind
    public let number: String
    public let fields: PartnerFields
    public let terms: Guid?
    /// What new invoices are in.
    public let currency: String
}

public struct DocumentLine: Equatable, Sendable {
    /// Nil while it is not in the book.
    public var guid: Guid?
    public var day: String
    public var text: String
    public var action: String
    /// Negative on a credit note.
    public var quantity: Money
    public var price: Money
    /// Where the income or the expense goes.
    public var account: Guid?
    /// Only on an invoice. GnuCash has none on bills.
    public var discount: LineDiscount?
    public var tax: LineTax?
    /// Only on a voucher: with the card of the business, so the employee gets nothing back for it.
    public var isByCard: Bool
    /// Only on a bill or voucher: a customer is to pay for it.
    public var isCharged: Bool
    /// The invoice that a line of a bill is on as well, and the other way round.
    public var other: Guid?

    public init(
        guid: Guid? = nil, day: String, text: String, action: String = "", quantity: Money, price: Money, account: Guid?,
        discount: LineDiscount? = nil, tax: LineTax? = nil, isByCard: Bool = false, isCharged: Bool = false,
        other: Guid? = nil
    ) {
        self.isCharged = isCharged
        self.other = other
        self.isByCard = isByCard
        self.guid = guid
        self.day = day
        self.text = text
        self.action = action
        self.quantity = quantity
        self.price = price
        self.account = account
        self.discount = discount
        self.tax = tax
    }

    /// Quantity times price, before any discount or tax. Half a cent goes away from zero.
    public func amount(fraction: Int64 = 100) throws -> Money {
        let exact = try Money.multiply(quantity, price)
        let (scaled, isTooMuch) = exact.num.magnitude.multipliedReportingOverflow(by: UInt64(fraction) * 2)
        guard !isTooMuch else { throw MoneyError.overflow }
        let units = Int64((scaled + UInt64(exact.denom)) / (UInt64(exact.denom) * 2))
        return try Money(num: exact.num < 0 ? -units : units, denom: fraction)
    }
}

public struct BusinessDocument: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let kind: BusinessKind
    public let number: String
    public let partner: Guid
    /// What it is for, when the customer has several jobs.
    public let job: Guid?
    public let opened: String
    /// Nil while it is a draft, which no account knows of.
    public let posted: String?
    /// For a draft, only when somebody said so.
    public let due: String?
    public let reference: String
    public let notes: String
    public let currency: String
    public let terms: Guid?
    public let isCreditNote: Bool
    public let lines: [DocumentLine]
    /// What they come to. Nil when that cannot be worked out: a tax is missing, say.
    public let worked: WorkedLines?
    /// Nil for a draft that cannot be worked out.
    public let total: Money?
    /// What is still to be paid. Negative when it is a credit.
    public let open: Money
    /// What the card of the business has paid.
    public let card: Money
    /// The customer, or the job, who is to pay for the lines of a bill or voucher that say so.
    public let chargeTo: Guid?
    public let transaction: Guid?
    public let account: Guid?
    /// The transactions that paid it, the oldest first.
    public let payments: [Payment]
    /// A page on the web, or a file on a computer. Empty for none.
    public let link: String

    public struct Payment: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let day: String
        public let amount: Money
        /// The bank account, say. Nil when it was no money, but a credit note.
        public let account: Guid?
    }

    /// What a payment can be for: all that is open, or of a draft what no card has paid.
    public var toPay: Money {
        guard posted == nil else { return open }
        return ((try? Money.subtract(total ?? .zero, card)) ?? .zero).normalized()
    }
}

public enum BusinessError: Error, Equatable, Sendable {
    case nameMissing
    case unknownPartner
    case partnerInUse
    case unknownDocument
    case posted
    case notPosted
    case noLines
    case lineWithoutAccount
    case unknownTax
    case taxInUse
    case taxMissing
    case unknownTerms
    case unknownJob
    case jobInUse
    case otherCurrency
    /// Nothing says what one of these is worth in the other.
    case noPrice(of: String, in: String)
    case hasPayments
    /// More than what is open.
    case tooMuch
    case nothingToPay
    /// Another payment came after this one, and stands on it.
    case paidLater
    case wrongAccount
    /// A part was paid by card, so the rest cannot be paid in parts.
    case partlyByCard
    /// The card's statement was reconciled with it.
    case reconciled
    /// A line of it is on an invoice too.
    case onInvoice
}

extension BookStore {
    // MARK: Customers and vendors

    public func partners(_ kind: BusinessKind) throws -> [Partner] {
        guard let document else { throw BookStoreError.cannotOpen }
        let own = document.currency()?.code ?? "USD"
        return document.owners(kind).map { .init(id: $0.guid, kind: kind, number: $0.number, fields: $0.fields, terms: $0.terms, currency: $0.currency ?? own) }
            .sorted { ($0.fields.name.lowercased(), $0.id.rawValue) < ($1.fields.name.lowercased(), $1.id.rawValue) }
    }

    /// Without a number, it gets the next one.
    @discardableResult
    public func addPartner(_ kind: BusinessKind, _ fields: PartnerFields, number: String = "", currency: String? = nil, as guid: Guid? = nil, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let id = try add(kind, fields, number: number, currency: currency, as: guid ?? ids.guid(), to: document)
        try save()
        return id
    }

    private func add(_ kind: BusinessKind, _ fields: PartnerFields, number: String, currency: String? = nil, as guid: Guid, to document: XMLBookDocument) throws -> Guid {
        guard !fields.name.isEmpty else { throw BusinessError.nameMissing }
        try check(fields.card, in: document)
        let number = number.isEmpty ? next(kind.partnerCounter, taken: document.owners(kind).map(\.number), in: document) : number
        document.addOwner(guid, kind, number: number, fields, currency: currency ?? document.currency()?.code ?? "USD")
        return guid
    }

    private func check(_ card: Guid?, in document: XMLBookDocument) throws {
        guard let card else { return }
        guard document.account(card)?.type == "CREDIT" else { throw BusinessError.wrongAccount }
        guard document.foreignAccounts()[card] == nil else { throw BusinessError.otherCurrency }
    }

    /// `terms` and `currency` are for new invoices. Without them, those it has stay.
    public func changePartner(_ guid: Guid, _ fields: PartnerFields, terms: Guid?? = nil, currency: String? = nil) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let old = BusinessKind.allCases.flatMap(document.owners).first(where: { $0.guid == guid }) else {
            throw BusinessError.unknownPartner
        }
        guard !fields.name.isEmpty else { throw BusinessError.nameMissing }
        try check(fields.card, in: document)
        if case .some(.some(let new)) = terms, document.billTerm(new) == nil { throw BusinessError.unknownTerms }
        document.changeOwner(guid, number: old.number, fields)
        if let currency, currency != old.currency { document.setCurrency(currency, ofOwner: guid) }
        if let terms { document.setTerms(terms, ofOwner: guid) }
        try save()
    }

    public func deletePartner(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard !document.ownerInUse(guid) else { throw BusinessError.partnerInUse }
        document.deleteOwner(guid)
        try save()
    }

    /// GnuCash's own way to count, six digits long unless the book says something else, past any that were given by hand.
    func next(_ counter: String, taken: [String], in document: XMLBookDocument) -> String { Self.next(counter, taken: taken, in: document) }

    static func next(_ counter: String, taken: [String], in document: XMLBookDocument) -> String {
        let format = NumberFormat(document.counterFormat(counter)) ?? .usual, next = last(counter, format, taken: taken, in: document) + 1
        document.setCounter(counter, next)
        return format.text(next)
    }

    // MARK: Invoices and bills

    public func documents() throws -> [BusinessDocument] {
        guard let document else { throw BookStoreError.cannotOpen }
        let rows = document.documents()
        guard !rows.isEmpty else { return [] }
        let lines = document.documentLines()
        let cards = Set(document.owners(.voucher).filter { $0.fields.card != nil }.map(\.guid))
        let tables = Dictionary(document.taxTables().map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
        let lots = Set(rows.compactMap(\.lot))
        var inLot: [Guid: [(transaction: StoredTransaction, value: Money)]] = [:]
        for transaction in try transactions() {
            for (lot, value) in transaction.lots where lots.contains(lot) { inLot[lot, default: []].append((transaction, value)) }
        }
        return try rows.map { row in
            let own = lines[row.guid] ?? []
            // A bill is owed, so its account counts it as negative.
            func turned(_ money: Money) -> Money { row.kind == .invoice ? money : money.negated() }
            let entries = row.lot.flatMap { inLot[$0] } ?? []
            let open = try entries.reduce(Money.zero) { try Money.add($0, turned($1.value)) }
            let worked = try? WorkedLines(own, coins: Money.coins(of: row.currency)) { tables[$0] }
            let card: Money = cards.contains(row.owner) ? try Self.byCard(own, worked).normalized() : .zero
            let total: Money? = if let id = row.transaction, let entry = entries.first(where: { $0.transaction.guid == id }) {
                try Money.add(turned(entry.value), card)
            } else {
                worked?.total
            }
            return BusinessDocument(
                id: row.guid, kind: row.kind, number: row.number, partner: row.owner, job: row.job, opened: row.opened, posted: row.posted,
                due: row.transaction.flatMap(document.dueDay) ?? row.terms.flatMap(document.billTerm).flatMap {
                    try? billTermDueDate(postingDate: row.opened, term: $0)
                } ?? row.due, reference: row.reference, notes: row.notes,
                currency: row.currency, terms: row.terms, isCreditNote: row.isCreditNote, lines: own, worked: worked, total: total?.normalized(),
                open: open.normalized(), card: card, chargeTo: row.chargeTo, transaction: row.transaction, account: row.account,
                payments: entries.filter { $0.transaction.guid != row.transaction }.map { entry in
                    .init(
                        id: entry.transaction.guid, day: entry.transaction.date, amount: turned(entry.value).negated(),
                        account: entry.transaction.splits.first { $0.accountGuid != row.account }?.accountGuid)
                }.sorted { ($0.day, $0.id.rawValue) < ($1.day, $1.id.rawValue) }, link: row.link)
        }
    }

    /// Without the sales tax, which GnuCash takes for paid by the employee.
    private static func byCard(_ lines: [DocumentLine], _ worked: WorkedLines?) throws -> Money {
        guard let worked else { return .zero }
        return try zip(lines, worked.nets).filter(\.0.isByCard).reduce(.zero) { try Money.add($0, $1.1) }
    }

    /// Also when it is posted. Empty takes it off.
    public func link(_ link: String, toDocument guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.documents().contains(where: { $0.guid == guid }) else { throw BusinessError.unknownDocument }
        document.setLink(link, ofDocument: guid)
        try save()
    }

    public func document(_ guid: Guid) throws -> BusinessDocument {
        guard let found = try documents().first(where: { $0.id == guid }) else { throw BusinessError.unknownDocument }
        return found
    }

    /// Everything on a draft.
    public struct DocumentFields: Sendable {
        public var partner: Guid
        /// Empty for the next one.
        public var number: String
        public var opened: String
        public var reference: String
        public var notes: String
        public var terms: Guid?
        public var due: String?
        public var lines: [DocumentLine]
        /// Then the quantities are negative. Only counts for a new one.
        public var isCreditNote: Bool
        /// Nil keeps the job it has, as long as its partner stays.
        public var job: Guid??
        /// Of a bill or voucher. Nil keeps the one it has.
        public var chargeTo: Guid??

        public init(
            partner: Guid, number: String = "", opened: String, reference: String = "", notes: String = "", terms: Guid? = nil,
            due: String? = nil, lines: [DocumentLine], isCreditNote: Bool = false, job: Guid?? = nil, chargeTo: Guid?? = nil
        ) {
            self.chargeTo = chargeTo
            self.job = job
            self.isCreditNote = isCreditNote
            self.due = due
            self.partner = partner
            self.number = number
            self.opened = opened
            self.reference = reference
            self.notes = notes
            self.terms = terms
            self.lines = lines
        }
    }

    /// New, or a draft that is changed.
    @discardableResult
    public func saveDraft(_ kind: BusinessKind, _ fields: DocumentFields, as guid: Guid, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        try write(kind, fields, as: guid, to: document, ids: ids)
        try save()
        return guid
    }

    func write(_ kind: BusinessKind, _ fields: DocumentFields, in code: String? = nil, as guid: Guid, to document: XMLBookDocument, ids: any IDGenerator) throws {
        guard let owner = document.owners(kind).first(where: { $0.guid == fields.partner }) else { throw BusinessError.unknownPartner }
        guard Self.isDate(fields.opened), fields.due.map(Self.isDate) ?? true, fields.lines.allSatisfy({ Self.isDate($0.day) }) else { throw JournalError.invalidDate }
        let foreign = document.foreignAccounts()
        for account in fields.lines.compactMap(\.account) {
            guard document.account(account) != nil else { throw JournalError.unknownAccount(account) }
            guard foreign[account]?.isCurrency != false else { throw BusinessError.wrongAccount }
        }
        if let terms = fields.terms, document.billTerm(terms) == nil { throw BusinessError.unknownTerms }
        for tax in fields.lines.compactMap(\.tax) where document.taxTable(tax.table) == nil { throw BusinessError.unknownTax }
        let own = document.currency()?.code ?? "USD", currency = code ?? owner.currency ?? own
        let all = document.documents(), old = all.first { $0.guid == guid }
        let job = fields.job ?? (old?.owner == fields.partner ? old?.job : nil)
        if let job, !document.jobs().contains(where: { $0.id == job && $0.partner == fields.partner }) { throw BusinessError.unknownJob }
        if let old {
            guard old.posted == nil else { throw BusinessError.posted }
            guard old.kind == kind else { throw BusinessError.unknownDocument }
            // It stays in its own currency, whatever new ones are in.
            guard old.currency == currency || old.owner == fields.partner else { throw BusinessError.otherCurrency }
            if kind != .invoice, try isOnInvoice(guid, in: document) { throw BusinessError.onInvoice }
        } else {
            document.addDocument(guid, kind, owner: fields.partner, currency: currency)
            if fields.isCreditNote { document.markCreditNote(guid) }
        }
        let number = fields.number.isEmpty
            ? next(kind.counter, taken: all.filter { $0.kind == kind }.map(\.number), in: document) : fields.number
        document.changeDocument(
            guid, number: number, owner: old?.owner == fields.partner && old?.job == job ? nil : (kind, fields.partner, job),
            opened: fields.opened, reference: fields.reference, notes: fields.notes, terms: fields.terms,
            due: fields.due)
        if kind == .invoice {
            // The costs that it takes over have to be this customer's.
            let own = Set(document.documentLines()[guid]?.compactMap(\.guid) ?? []), costs = try costs()
            for line in fields.lines.compactMap(\.guid) where !own.contains(line) {
                if let cost = costs.first(where: { $0.line.guid == line }), cost.customer != fields.partner { throw BusinessError.unknownPartner }
            }
        } else if case .some(let owner) = fields.chargeTo {
            if let owner, customer(of: owner, in: document) == nil { throw BusinessError.unknownPartner }
            document.setCharge(guid, to: owner)
        }
        document.setLines(fields.lines, of: guid, kind, ids: ids)
    }

    private func isOnInvoice(_ bill: Guid, in document: XMLBookDocument) throws -> Bool {
        document.documentLines()[bill]?.contains { $0.other != nil } == true
    }

    private func customer(of owner: Guid, in document: XMLBookDocument) -> Guid? {
        document.jobs().first { $0.id == owner && $0.kind == .invoice }?.partner ?? document.owners(.invoice).first { $0.guid == owner }?.guid
    }

    /// A line of a bill or voucher that a customer is to pay for, and that is on no invoice yet.
    public struct Cost: Equatable, Sendable {
        public let line: DocumentLine
        public let document: Guid
        public let customer: Guid
        public let job: Guid?
    }

    /// Those of drafts wait for the draft, unless the book counts only what is paid: then every unpaid bill is one.
    public func costs() throws -> [Cost] {
        guard let document else { throw BookStoreError.cannotOpen }
        let lines = document.documentLines(), isCash = document.isCashBasis == true
        let currencies = Dictionary(document.owners(.invoice).map { ($0.guid, $0.currency) }, uniquingKeysWith: { first, _ in first })
        return document.documents().filter { $0.posted != nil || isCash }.flatMap { row -> [Cost] in
            guard let owner = row.chargeTo, let customer = customer(of: owner, in: document),
                  currencies[customer].flatMap({ $0 }).map({ $0 == row.currency }) ?? true else { return [] }
            return (lines[row.guid] ?? []).filter { $0.isCharged && $0.other == nil }
                .map { .init(line: $0, document: row.guid, customer: customer, job: owner == customer ? nil : owner) }
        }.sorted { ($0.line.day, $0.line.guid?.rawValue ?? "") < ($1.line.day, $1.line.guid?.rawValue ?? "") }
    }

    public func deleteDraft(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let old = document.documents().first(where: { $0.guid == guid }) else { throw BusinessError.unknownDocument }
        guard old.posted == nil else { throw BusinessError.posted }
        if old.kind != .invoice, try isOnInvoice(guid, in: document) { throw BusinessError.onInvoice }
        document.deleteDocument(guid)
        try save()
    }

    // MARK: Posting and paying

    /// Puts it into the accounts: what is owed on one side, income or expenses on the
    /// other. With terms, they say when it is due.
    /// `memo` stands beside what is owed and the taxes. `isSeparate` keeps one side for each line, with its text.
    public func post(
        document guid: Guid, on day: String, due: String, account: Guid, memo: String = "", isSeparate: Bool = false, ids: any IDGenerator
    ) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        try enter(guid, on: day, due: due, account: account, memo: memo, isSeparate: isSeparate, in: document, ids: ids)
        try save()
    }

    func enter(
        _ guid: Guid, on day: String, due: String, account: Guid, memo: String = "", isSeparate: Bool = false, in document: XMLBookDocument,
        ids: any IDGenerator
    ) throws {
        guard let row = document.documents().first(where: { $0.guid == guid }) else { throw BusinessError.unknownDocument }
        guard row.posted == nil else { throw BusinessError.posted }
        guard Self.isDate(day), Self.isDate(due) else { throw JournalError.invalidDate }
        let foreign = document.foreignAccounts(), own = document.currency()?.code ?? row.currency
        guard document.account(account)?.type == row.kind.accountType, (foreign[account]?.code ?? own) == row.currency else {
            throw BusinessError.wrongAccount
        }
        let lines = document.documentLines()[guid] ?? []
        guard !lines.isEmpty else { throw BusinessError.noLines }
        // One side for each account, as GnuCash does it unless told otherwise.
        var sides: [(account: Guid, value: Money, memo: String)] = [], total = Money.zero
        let worked = try WorkedLines(lines, coins: Money.coins(of: row.currency), table: document.taxTable)
        for (share, words) in isSeparate ? try Self.separate(lines, worked, memo) : try Self.shares(lines, worked).map({ (share: $0, memo: memo) }) {
            guard document.account(share.account) != nil else { throw JournalError.unknownAccount(share.account) }
            guard foreign[share.account]?.isCurrency != false else { throw BusinessError.wrongAccount }
            let value = row.kind == .invoice ? share.amount.negated() : share.amount
            total = try Money.add(total, value.negated())
            sides.append((share.account, value, words))
        }
        // What the card paid is owed to nobody. Each is one line of the card's statement.
        if row.kind == .voucher, let card = document.owners(.voucher).first(where: { $0.guid == row.owner })?.fields.card {
            guard document.account(card) != nil, card != account else { throw BusinessError.wrongAccount }
            for (line, net) in zip(lines, worked.nets) where line.isByCard && net.num != 0 {
                total = try Money.add(total, net)
                sides.append((card, net.negated(), isSeparate ? line.text : memo))
            }
        }
        document.freezeTaxes(of: guid, ids: ids)
        document.freezeTerms(of: guid, ids: ids)
        let due = try row.terms.flatMap(document.billTerm).map { try billTermDueDate(postingDate: day, term: $0) } ?? due
        let owner = document.owners(row.kind).first { $0.guid == row.owner }?.fields.name ?? ""
        let transaction = ids.guid(), side = ids.guid(), table = try currencyTable()
        var splits = [(accountGuid: account, value: total, splitGuid: side)], quantities: [Guid: Money] = [:], memos = memo.isEmpty ? [:] : [side: memo]
        for (account, value, words) in sides {
            // An account in another currency gets what it is worth that day.
            let id = ids.guid(), unit = foreign[account]?.code ?? own
            splits.append((accountGuid: account, value: value, splitGuid: id))
            if !words.isEmpty { memos[id] = words }
            guard unit != row.currency else { continue }
            guard let worth = try table.worth(of: value, in: row.currency, as: unit, on: day) else { throw BusinessError.noPrice(of: row.currency, in: unit) }
            quantities[id] = worth
        }
        document.postTransaction(
            guid: transaction, date: day, description: owner, splits: splits, currency: row.currency == own ? nil : row.currency, quantities: quantities)
        document.setDetails(transaction, number: row.number, notes: nil, memos: memos)
        let word = row.isCreditNote ? "Credit Note" : row.kind.pick("Invoice", "Bill", "Expense")
        document.setAction(word, of: transaction)
        document.markPosted(
            row, day: day, due: due, transaction: transaction, side: side, lot: ids.guid(), account: account,
            title: "\(word) \(row.number)")
    }

    /// The same with a side for each line, and one for each tax, as GnuCash does it when told to.
    private static func separate(_ lines: [DocumentLine], _ worked: WorkedLines, _ memo: String) throws -> [(share: WorkedLines.Share, memo: String)] {
        var all: [(share: WorkedLines.Share, memo: String)] = try zip(lines, worked.nets).map { line, net in
            guard let account = line.account else { throw BusinessError.lineWithoutAccount }
            return (.init(account: account, amount: net), line.text)
        }
        let first = all.count
        for tax in worked.taxes where tax.amount.num != 0 {
            if let index = all[first...].firstIndex(where: { $0.share.account == tax.account }) {
                all[index].share = .init(account: tax.account, amount: try Money.add(all[index].share.amount, tax.amount))
            } else {
                all.append((tax, memo))
            }
        }
        return all
    }

    /// What goes to which account: the lines first, then the taxes. One entry for each account.
    static func shares(_ lines: [DocumentLine], _ worked: WorkedLines) throws -> [WorkedLines.Share] {
        var shares: [WorkedLines.Share] = []
        func add(_ account: Guid, _ amount: Money) throws {
            if let index = shares.firstIndex(where: { $0.account == account }) {
                shares[index] = .init(account: account, amount: try Money.add(shares[index].amount, amount))
            } else {
                shares.append(.init(account: account, amount: amount))
            }
        }
        for (line, net) in zip(lines, worked.nets) {
            guard let account = line.account else { throw BusinessError.lineWithoutAccount }
            try add(account, net)
        }
        for tax in worked.taxes where tax.amount.num != 0 { try add(tax.account, tax.amount) }
        return shares
    }

    /// What lines come to that are not in the book yet.
    public func worth(_ lines: [DocumentLine]) throws -> Money {
        guard let document else { throw BookStoreError.cannotOpen }
        return try WorkedLines(lines, table: document.taxTable).total
    }

    // MARK: Sales taxes

    /// Those that can be chosen. The ones that posted invoices keep for themselves are hidden.
    public func taxTables() throws -> [TaxTable] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.taxTables().sorted { ($0.name.lowercased(), $0.guid.rawValue) < ($1.name.lowercased(), $1.guid.rawValue) }
    }

    /// New, or changed. What is posted keeps the tax it had.
    public func saveTaxTable(_ guid: Guid, name: String, _ entries: [TaxTableEntry]) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard !name.isEmpty else { throw BusinessError.nameMissing }
        guard !entries.isEmpty else { throw BusinessError.taxMissing }
        let foreign = document.foreignAccounts()
        for entry in entries {
            guard document.account(entry.accountGuid) != nil else { throw JournalError.unknownAccount(entry.accountGuid) }
            guard foreign[entry.accountGuid]?.isCurrency != false else { throw BusinessError.wrongAccount }
        }
        if document.taxTable(guid) == nil {
            document.createTaxTable(guid: guid, name: name, entries: entries)
        } else {
            document.updateTaxTable(guid, name: name, invisible: false, entries: entries)
        }
        try save()
    }

    public func deleteTaxTable(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.taxTable(guid) != nil else { throw BusinessError.unknownTax }
        guard !document.taxTableInUse(guid) else { throw BusinessError.taxInUse }
        document.deleteTaxTable(guid)
        try save()
    }

    /// Back to a draft. Payments go first.
    public func unpost(document guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        let found = try self.document(guid)
        guard found.posted != nil else { throw BusinessError.notPosted }
        guard found.payments.isEmpty else { throw BusinessError.hasPayments }
        try checkCard(found, in: document)
        guard let row = document.documents().first(where: { $0.guid == guid }) else { throw BusinessError.unknownDocument }
        document.unpost(row)
        try save()
    }

    /// Taking it away would leave a hole in a statement that is done.
    func checkCard(_ found: BusinessDocument, in document: XMLBookDocument) throws {
        guard let transaction = found.transaction else { return }
        if document.sides(of: transaction).contains(where: { $0.account != found.account && $0.state == "y" }) { throw BusinessError.reconciled }
    }

    /// All of what is open, or a part, of one that is posted.
    @discardableResult
    public func pay(
        document guid: Guid, _ amount: Money, on day: String, account: Guid, number: String = "", memo: String = "",
        as id: Guid? = nil, ids: any IDGenerator
    ) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard Self.isDate(day) else { throw JournalError.invalidDate }
        guard amount.num > 0 else { throw BusinessError.nothingToPay }
        if let id, document.transaction(id) != nil { return id }
        let transaction = try enterPayment(
            [(guid, amount)], .init(id: id ?? ids.guid(), amount: amount, day: day, account: account, number: number, memo: memo),
            in: document, ids: ids)
        try save()
        return transaction
    }

    // MARK: Many at once

    public struct NewDocument: Sendable {
        public enum Owner: Sendable {
            case known(Guid)
            case new(PartnerFields, number: String)
        }

        public var owner: Owner
        /// Its partner is taken from `owner`.
        public var fields: DocumentFields
        /// A draft that this takes the place of.
        public var replaces: Guid?
        /// Nil for a draft.
        public var posting: (day: String, due: String)?

        public init(owner: Owner, fields: DocumentFields, replaces: Guid? = nil, posting: (day: String, due: String)? = nil) {
            self.owner = owner
            self.fields = fields
            self.replaces = replaces
            self.posting = posting
        }
    }

    /// All of them with one save, or none. `accounts` are where what is owed goes, by currency.
    public func add(_ documents: [NewDocument], _ kind: BusinessKind, accounts: [String: Guid], ids: any IDGenerator) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        var added: [String: Guid] = [:]
        do {
            for new in documents {
                var fields = new.fields
                switch new.owner {
                case .known(let guid): fields.partner = guid
                case .new(let partner, let number):
                    // The same new customer can be on several.
                    let key = "\(number)\n\(partner.name.lowercased())"
                    if added[key] == nil { added[key] = try add(kind, partner, number: number, as: ids.guid(), to: document) }
                    if let guid = added[key] { fields.partner = guid }
                }
                let guid = new.replaces ?? ids.guid()
                try write(kind, fields, as: guid, to: document, ids: ids)
                if let posting = new.posting {
                    let code = document.documents().first { $0.guid == guid }?.currency
                    guard let account = code.flatMap({ accounts[$0] }) else { throw BusinessError.wrongAccount }
                    try enter(guid, on: posting.day, due: posting.due, account: account, in: document, ids: ids)
                }
            }
            try save()
        } catch {
            try reload()
            throw error
        }
    }
}
