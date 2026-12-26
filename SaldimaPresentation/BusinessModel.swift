// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Invoices to customers and bills from vendors: what is open, what is a draft, what is done.
@MainActor
@Observable
public final class BusinessModel {
    public typealias Document = ListBusiness.Document

    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let title: String
        public let subtitle: String
        public let amount: String
        public let isLate: Bool
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public let title: String
        public let rows: [Row]
        public var id: String { title }
    }

    public var kind = BusinessKind.invoice
    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?

    private var known: [BusinessKind: ListBusiness.Reply] = [:]
    let tools: any ToolCaller
    let overview: OverviewModel
    let clock: any Clock
    let ids: any IDGenerator
    let when: WhenText
    private let onChange: @MainActor () async -> Void

    public init(
        tools: any ToolCaller, overview: OverviewModel, clock: any Clock, ids: any IDGenerator, when: WhenText,
        onChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.tools = tools
        self.overview = overview
        self.clock = clock
        self.ids = ids
        self.when = when
        self.onChange = onChange
    }

    public func load() async {
        do {
            for kind in BusinessKind.allCases { known[kind] = try await tools.call(ListBusiness(kind: kind)) }
            trouble = nil
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: What shows

    public var isKnown: Bool { known[kind] != nil }
    /// Whether the front page has anything to say about it.
    public var isUsed: Bool { known.values.contains { !$0.documents.isEmpty } }

    /// "$350.00 to come in", and what is to be paid.
    public var summary: String {
        let parts = BusinessKind.allCases.compactMap { kind -> String? in
            guard let known = known[kind], let open = Self.sum(known.documents.map(\.open)), open.num != 0 else { return nil }
            let amount = text(open, known.currency)
            return kind == .invoice ? say("\(amount) to come in") : say("\(amount) to pay")
        }
        return parts.isEmpty ? say("Nothing open") : parts.joined(separator: ", ")
    }

    public var documents: [Document] { known[kind]?.documents ?? [] }
    public var partners: [ListBusiness.Partner] { known[kind]?.partners ?? [] }
    public func document(_ id: Guid) -> Document? { known.values.lazy.flatMap(\.documents).first { $0.id == id } }
    public func kind(of id: Guid) -> BusinessKind {
        known[.bill]?.documents.contains { $0.id == id } == true ? .bill : .invoice
    }

    public var sections: [Section] {
        if isCash == true {
            // Unpaid ones are drafts to GnuCash, and just unpaid to anybody else.
            let paid = documents.filter { $0.posted != nil && Self.isZero($0.open) }.sorted { ($0.opened, $0.number) > ($1.opened, $1.number) }
            let unpaid = documents.filter { $0.posted == nil || !Self.isZero($0.open) }.sorted { ($0.opened, $0.number) < ($1.opened, $1.number) }
            return [(say("Not paid"), unpaid), (say("Paid"), paid)].compactMap { title, all in
                all.isEmpty ? nil : Section(title: title, rows: all.map(row))
            }
        }
        let open = documents.filter { $0.posted != nil && !Self.isZero($0.open) }
            .sorted { ($0.due ?? $0.opened, $0.number) < ($1.due ?? $1.opened, $1.number) }
        let drafts = documents.filter { $0.posted == nil }.sorted { ($0.opened, $0.number) > ($1.opened, $1.number) }
        let done = documents.filter { $0.posted != nil && Self.isZero($0.open) }.sorted { ($0.opened, $0.number) > ($1.opened, $1.number) }
        return [(say("Open", about: "invoices"), open), (say("Drafts"), drafts), (say("Paid"), done)].compactMap { title, all in
            all.isEmpty ? nil : Section(title: title, rows: all.map(row))
        }
    }

    private func row(_ one: Document) -> Row {
        let isOpen = !Self.isZero(one.open), today = when.dayOf(clock.now())
        let isLate = isOpen && one.due.map { $0 < today } ?? false && !one.open.rawValue.hasPrefix("-")
        let day = if isOpen, let due = one.due { isLate ? say("overdue since \(when.fullDay(due))") : say("due \(when.fullDay(due))") } else {
            when.fullDay(one.opened)
        }
        return Row(
            id: one.id, title: one.partnerName.isEmpty ? say("No name") : one.partnerName,
            subtitle: "\(Self.word(one, kind)) \(one.number), \(day)",
            amount: isOpen ? money(one.open) : one.total.map(money) ?? say("With sales tax"), isLate: isLate)
    }

    public static func word(_ one: Document, _ kind: BusinessKind) -> String {
        one.isCreditNote ? say("Credit note") : kind == .invoice ? say("Invoice") : say("Bill")
    }

    public func money(_ amount: Amount) -> String { AmountText.text(amount, currency: known[kind]?.currency ?? "USD") }

    public func dayText(_ day: Day) -> String { when.fullDay(day) }
    public func accountName(_ id: Guid?) -> String? { id.flatMap(overview.account)?.name }

    private func text(_ money: Money, _ currency: String) -> String {
        (try? money.formatted(fraction: 100)).flatMap(Amount.init).map { AmountText.text($0, currency: currency) } ?? ""
    }

    static func isZero(_ amount: Amount) -> Bool { (try? Money.parseExact(amount.rawValue).num == 0) ?? true }

    static func sum(_ amounts: [Amount]) -> Money? {
        try? amounts.reduce(Money.zero) { try Money.add($0, Money.parseExact($1.rawValue)) }
    }

    // MARK: Changing one

    /// True: an invoice is income once it is paid. False: on its own date. Nil: not said yet.
    public var isCash: Bool? { known[kind]?.isCash }

    public func setCash(_ isCash: Bool) async { await run { _ = try await $0.call(SetCashBasis(isCash: isCash)) } }

    /// What waits for money, for the one who looks at the bank's transactions.
    func open(_ kind: BusinessKind) -> [Document] {
        (known[kind]?.documents ?? []).filter { !$0.isCreditNote && !Self.isZero($0.open) && !$0.open.rawValue.hasPrefix("-") }
            .sorted { ($0.opened, $0.number) < ($1.opened, $1.number) }
    }

    /// On the cash basis, only a payment posts one.
    public func canPost(_ one: Document) -> Bool { isCash != true && one.posted == nil && one.canEdit && !one.lines.isEmpty }

    public func canPay(_ one: Document) -> Bool { !one.isCreditNote && !Self.isZero(one.open) && !one.open.rawValue.hasPrefix("-") }

    /// Its own date, and thirty days on.
    public func postingDays(_ one: Document) -> (day: Date, due: Date) {
        let day = when.date(of: one.opened) ?? clock.now()
        return (day, day.addingTimeInterval(30 * 86_400))
    }

    public func post(_ id: Guid, on day: Date, due: Date) async {
        await move(id, .post(on: when.dayOf(day), due: when.dayOf(max(day, due))))
    }

    public func unpost(_ id: Guid) async { await move(id, .unpost) }
    public func delete(_ id: Guid) async { await move(id, .delete) }

    public func takeBack(payment id: Guid) async { await run { _ = try await $0.call(TakeBackPayment(paymentId: id)) } }

    public func savePartner(_ id: Guid, _ text: PartnerText) async {
        let card = text.card
        await run { _ = try await $0.call(SavePartner(id: id, card: card)) }
    }
    public func deletePartner(_ id: Guid) async { await run { _ = try await $0.call(SavePartner(id: id, card: nil)) } }

    private func move(_ id: Guid, _ step: MoveDocument.Step) async { await run { _ = try await $0.call(MoveDocument(id: id, step: step)) } }

    /// True when it was done.
    @discardableResult
    func run(_ work: (any ToolCaller) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            try await work(tools)
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return false
        }
        await load()
        await onChange()
        return true
    }
}

/// A customer or vendor as it is typed, with the address in one piece.
public struct PartnerText: Equatable, Sendable {
    public var name, contact, address, phone, email, notes: String

    public init(_ partner: ListBusiness.Partner) {
        let card = partner.card
        (name, contact, phone, email, notes) = (card.name, card.contact, card.phone, card.email, card.notes)
        address = card.address.joined(separator: "\n")
    }

    var card: PartnerCard {
        PartnerCard(
            name: name, contact: contact, address: address.split(separator: "\n", maxSplits: 3).map { String($0).replacing("\n", with: ", ") },
            phone: phone, email: email, notes: notes)
    }
}

/// One line of the form.
public struct DocumentFormLine: Equatable, Identifiable, Sendable {
    public let id: Guid
    let known: Guid?
    let date: Day?
    public var text = ""
    public var quantity = "1"
    public var price = ""
    public var account: Guid?
}

/// A new draft, or one that is changed.
@MainActor
@Observable
public final class DocumentFormModel: Identifiable {
    public let kind: BusinessKind
    public let isNew: Bool
    public private(set) var isSaved = false
    public var partner: Guid?
    /// Typed instead of chosen: someone new.
    public var newName = ""
    public var number = ""
    public var opened: Date
    public var reference = ""
    public var notes = ""
    public var lines: [DocumentFormLine]
    private let documentId: Guid
    private let business: BusinessModel

    public init(_ business: BusinessModel, editing old: BusinessModel.Document? = nil) {
        self.business = business
        kind = old.map { business.kind(of: $0.id) } ?? business.kind
        isNew = old == nil
        documentId = old?.id ?? business.ids.guid()
        partner = old?.partnerId
        number = old?.number ?? ""
        opened = old.flatMap { business.when.date(of: $0.opened) } ?? business.clock.now()
        reference = old?.reference ?? ""
        notes = old?.notes ?? ""
        lines = old?.lines.map { line in
            DocumentFormLine(
                id: line.id ?? business.ids.guid(), known: line.id, date: line.date, text: line.text, quantity: AmountText.typed(line.quantity),
                price: AmountText.typed(line.price), account: line.accountId)
        } ?? []
        if lines.isEmpty { addLine() }
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var partners: [ListBusiness.Partner] { business.partners.filter { $0.isActive || $0.id == partner } }
    public var problem: String? { business.problem }
    public var isWorking: Bool { business.isWorking }

    /// The next line is most often for the same thing.
    public func addLine() {
        let habit = lines.last?.account ?? business.documents.sorted { $0.opened > $1.opened }.lazy.flatMap(\.lines).compactMap(\.accountId).first
        lines.append(DocumentFormLine(id: business.ids.guid(), known: nil, date: nil, account: habit))
    }

    /// Income for an invoice, expenses for a bill.
    public func categories(search: String) -> CategoryList {
        guard let book = business.overview.overview else { return CategoryList(nothing: ()) }
        return kind == .invoice ? .earning(book, search: search) : .spending(book, search: search)
    }

    public func accountName(_ id: Guid?) -> String? { id.flatMap(business.overview.account)?.name }

    private func isEmpty(_ line: DocumentFormLine) -> Bool { line.text.isEmpty && line.price.isEmpty }

    private func amount(_ line: DocumentFormLine) -> Money? {
        guard let quantity = InvoiceNumber.money(AmountText.plain(line.quantity)),
              let price = InvoiceNumber.money(AmountText.plain(line.price)) else { return nil }
        return try? DocumentLine(day: "", text: "", quantity: quantity, price: price, account: nil).amount()
    }

    public func amountText(_ line: DocumentFormLine) -> String? { amount(line).flatMap(text) }

    public var total: String? {
        let amounts = lines.filter { !isEmpty($0) }.map(amount)
        guard !amounts.isEmpty, !amounts.contains(nil) else { return nil }
        return (try? amounts.compactMap(\.self).reduce(Money.zero, Money.add)).flatMap(text)
    }

    private func text(_ money: Money) -> String? { (try? money.formatted(fraction: 100)).flatMap(Amount.init).map(business.money) }

    public var canSave: Bool {
        !isWorking && (partner != nil || !newName.trimmingCharacters(in: .whitespaces).isEmpty)
            && lines.allSatisfy { isEmpty($0) || amount($0) != nil }
    }

    public func save() async {
        guard canSave else { return }
        let day = business.when.dayOf(opened)
        let choice: PartnerChoice = partner.map { .known($0) } ?? .new(PartnerCard(name: newName), number: "")
        let call = SaveDocument(
            kind: kind, id: documentId, partner: choice, number: number, opened: day, reference: reference, notes: notes,
            lines: lines.filter { !isEmpty($0) }.map {
                .init(id: $0.known, date: $0.date ?? day, text: $0.text, quantity: AmountText.plain($0.quantity),
                      price: AmountText.plain($0.price), accountId: $0.account)
            })
        isSaved = await business.run { _ = try await $0.call(call) }
    }
}

/// Money that came in for an invoice, or went out for a bill.
@MainActor
@Observable
public final class PaymentFormModel: Identifiable {
    public let document: BusinessModel.Document
    public let kind: BusinessKind
    public private(set) var isSaved = false
    public var amount: String
    public var date: Date
    public var account: Guid?
    public var number = ""
    public var memo = ""
    /// What is in the book already and may be this payment.
    public private(set) var known: [ListPossiblePayments.Item] = []
    /// It is this one of them.
    public var existing: Guid?
    private let paymentId: Guid
    private let business: BusinessModel

    public init(_ document: BusinessModel.Document, _ business: BusinessModel) {
        self.document = document
        self.business = business
        kind = business.kind(of: document.id)
        paymentId = business.ids.guid()
        date = business.clock.now()
        amount = AmountText.typed(document.open.rawValue.replacing("-", with: ""))
        // Where the last one went.
        let last = business.documents.flatMap(\.payments).max { $0.date < $1.date }?.account
        account = accounts.first { $0.name == last }?.id ?? accounts.first?.id
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
    public var problem: String? { business.problem }
    public var isWorking: Bool { business.isWorking }
    public var open: String { business.money(document.open) }

    public var accounts: [CategoryList.Row] {
        guard let book = business.overview.overview else { return [] }
        return CategoryList.receiving(book, search: "").sections.filter { $0.title != say("Other") }.flatMap(\.rows)
            .filter { !LocalBook.isUnplaced($0.name) }
    }

    /// Looks for a payment that came with the bank's transactions, so that it is not entered twice.
    public func load() async {
        known = (try? await business.tools.call(ListPossiblePayments(documentId: document.id)).items) ?? []
    }

    public func title(_ item: ListPossiblePayments.Item) -> String { item.description.isEmpty ? say("No description") : item.description }
    public func detail(_ item: ListPossiblePayments.Item) -> String {
        [business.dayText(item.date), business.accountName(item.accountId)].compactMap(\.self).joined(separator: ", ")
    }
    public func amount(_ item: ListPossiblePayments.Item) -> String { business.money(item.amount) }

    public var canSave: Bool { !isWorking && (existing != nil || (account != nil && NewReceiptModel.amount(from: amount) != nil)) }

    public func save() async {
        if let item = known.first(where: { $0.id == existing }) {
            let call = PayDocument(
                id: document.id, paymentId: paymentId, amount: item.amount, date: item.date, accountId: item.accountId, existing: item.id)
            isSaved = await business.run { _ = try await $0.call(call) }
            return
        }
        guard canSave, let account, let amount = NewReceiptModel.amount(from: amount) else { return }
        let call = PayDocument(
            id: document.id, paymentId: paymentId, amount: amount, date: business.when.dayOf(date), accountId: account, number: number,
            memo: memo)
        isSaved = await business.run { _ = try await $0.call(call) }
    }
}
