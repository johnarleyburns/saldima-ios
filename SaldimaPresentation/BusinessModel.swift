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
    public let overview: OverviewModel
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
        // What goes to employees is to be paid like any bill.
        let parts = [[BusinessKind.invoice], [.bill, .voucher]].compactMap { kinds -> String? in
            let kind = kinds[0], all = kinds.flatMap { known[$0]?.documents ?? [] }
            guard let currency = known[kind]?.currency, let open = Self.worth(all), open.num != 0 else { return nil }
            let amount = text(open, currency)
            if let late = Self.worth(late(all)), late.num > 0 {
                let overdue = text(late, currency)
                return kind == .invoice ? say("\(amount) to come in, \(overdue) overdue") : say("\(amount) to pay, \(overdue) overdue")
            }
            // GnuCash reminds of these a week ahead, with a window. Here, a line does.
            if let soon = Self.worth(all.filter(isSoon)), soon.num > 0 {
                let next = text(soon, currency)
                return kind == .invoice ? say("\(amount) to come in, \(next) due within a week") : say("\(amount) to pay, \(next) due within a week")
            }
            return kind == .invoice ? say("\(amount) to come in") : say("\(amount) to pay")
        }
        return parts.isEmpty ? say("Nothing open") : parts.joined(separator: ", ")
    }

    // MARK: Finding

    /// One that was looked for, of any kind.
    public struct Found: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let kind: BusinessKind
        public let title: String
        public let subtitle: String
        public let amount: String
    }

    func partnersFound(_ fits: (String) -> Bool) -> [Found] {
        BusinessKind.allCases.flatMap { kind -> [Found] in
            let word = kind.pick(say("Customer"), say("Vendor"), say("Employee")), all = known[kind]?.partners ?? []
            let partners = all.filter { one in fits([one.number, one.card.name, one.card.contact, one.card.address.joined(separator: " "), one.card.phone, one.card.email, one.card.notes].joined(separator: " ")) }
                .map { Found(id: $0.id, kind: kind, title: $0.card.name, subtitle: word + " " + $0.number, amount: "") }
            let jobs = (known[kind]?.jobs ?? []).filter { fits([$0.number, $0.name, $0.reference].joined(separator: " ")) }.compactMap { job in
                all.first { $0.id == job.partnerId }.map { Found(id: $0.id, kind: kind, title: $0.card.name, subtitle: say("Job") + " " + job.name, amount: "") }
            }
            return partners + jobs.filter { job in !partners.contains { $0.id == job.id } }
        }
    }

    /// The newest first.
    func documentsFound(_ fits: (String) -> Bool) -> [Found] {
        BusinessKind.allCases.flatMap { kind in
            (known[kind]?.documents ?? []).filter { one in
                fits(([one.number, one.partnerName, one.notes, one.reference] + one.lines.map(\.text)).joined(separator: " "))
            }.map { one in
                (day: one.posted ?? one.opened, found: Found(
                    id: one.id, kind: kind, title: kind.pick(say("Invoice \(one.number)"), say("Bill \(one.number)"), say("Expense voucher \(one.number)")),
                    subtitle: [one.partnerName, when.fullDay(one.posted ?? one.opened)].filter { !$0.isEmpty }.joined(separator: ", "), amount: one.total.map { AmountText.text($0, currency: one.currency) } ?? ""))
            }
        }.sorted { $0.day > $1.day }.map(\.found)
    }

    // MARK: Reports

    /// Everything between the business and this customer, vendor or employee.
    public func report(on partner: Guid) -> ReportModel {
        let name = partnerName(partner)
        return report(on: .init(id: partner, name: name.isEmpty ? say("No name") : name, kind: kind))
    }

    public func report(on job: JobCard) -> ReportModel { report(on: .init(id: job.id, name: job.name, kind: kind, isJob: true)) }

    private func report(on party: ReportModel.Party) -> ReportModel { ReportModel(.party, about: party, tools: tools, clock: clock, when: when) }

    // MARK: What is due

    public struct Age: Equatable, Identifiable, Sendable {
        public let title: String
        public let amount: String
        public let isLate: Bool
        public var id: String { title }
    }

    private func isLate(_ one: Document) -> Bool {
        guard let due = one.due, due < when.dayOf(clock.now()) else { return false }
        return !Self.isZero(one.open) && !one.open.rawValue.hasPrefix("-")
    }

    private func isSoon(_ one: Document) -> Bool {
        let today = when.dayOf(clock.now())
        guard let due = one.due, due >= today, today.days(to: due) <= 7 else { return false }
        return !Self.isZero(one.open) && !one.open.rawValue.hasPrefix("-")
    }

    private func late(_ all: [Document]) -> [Document] { all.filter(isLate) }

    private var unpaid: [Document] { documents.filter { !Self.isZero($0.open) } }

    /// Nil when nothing is open.
    public var due: (total: String, late: String)? {
        guard let currency = known[kind]?.currency, !unpaid.isEmpty, let open = Self.worth(unpaid),
              let late = Self.worth(late(unpaid)) else { return nil }
        let amount = text(open, currency)
        return (
            kind == .invoice ? say("\(amount) to come in") : say("\(amount) to pay"),
            late.num > 0 ? say("\(text(late, currency)) overdue") : say("Nothing overdue"))
    }

    /// By how long ago it was due, in the steps of GnuCash's aging reports.
    public var ages: [Age] {
        guard let currency = known[kind]?.currency else { return [] }
        let today = when.dayOf(clock.now())
        let steps: [(String, ClosedRange<Int>)] = [
            (say("Not due yet"), Int.min...0), (say("1 to 30 days late"), 1...30), (say("31 to 60 days late"), 31...60),
            (say("61 to 90 days late"), 61...90), (say("More than 90 days late"), 91...Int.max),
        ]
        return steps.compactMap { title, days in
            let these = unpaid.filter { one in
                guard let due = one.due, due < today else { return days.contains(0) }
                return days.contains(due.days(to: today))
            }
            guard !these.isEmpty, let sum = Self.worth(these) else { return nil }
            return Age(title: title, amount: text(sum, currency), isLate: !days.contains(0))
        }
    }

    /// Who owes, or is owed, how much, with the most overdue first.
    public var debtors: [Row] {
        guard let own = known[kind]?.currency else { return [] }
        return Dictionary(grouping: unpaid, by: \.partnerId).compactMap { partner, all -> (row: Row, late: Money, open: Money)? in
            // One who is billed in euros owes euros.
            let isOne = Set(all.map(\.currency)).count == 1, currency = isOne ? all[0].currency : own
            let sum = { (some: [Document]) in isOne ? Self.sum(some.map(\.open)) : Self.worth(some) }
            guard let open = sum(all), let late = sum(late(all)), let name = all.first?.partnerName else { return nil }
            let numbers = all.sorted { ($0.opened, Natural($0.number)) < ($1.opened, Natural($1.number)) }.map(\.number).joined(separator: ", ")
            return (
                Row(
                    id: partner, title: name.isEmpty ? say("No name") : name,
                    subtitle: late.num > 0 ? "\(numbers), \(say("\(text(late, currency)) overdue"))" : numbers,
                    amount: text(open, currency), isLate: late.num > 0), late, open)
        }
        .sorted { one, other in
            for (left, right) in [(one.late, other.late), (one.open, other.open)] {
                if let difference = try? Money.subtract(left, right).num, difference != 0 { return difference > 0 }
            }
            return (one.row.title, one.row.id.rawValue) < (other.row.title, other.row.id.rawValue)
        }
        .map(\.row)
    }

    public var documents: [Document] { known[kind]?.documents ?? [] }
    public var taxRates: [TaxRate] { (known[kind]?.taxRates ?? []).filter { !$0.isHidden } }

    public var terms: [PaymentTerms] { (known[kind]?.terms ?? []).filter { !$0.isHidden } }
    public func terms(_ id: Guid?) -> PaymentTerms? { known.values.lazy.flatMap(\.terms).first { $0.id == id } }

    /// "Net 10", and what is off for paying early.
    public func detail(of terms: PaymentTerms) -> String {
        let due = terms.isDays ? say("Due after \(count: terms.dueDays) days") : say("Due on day \(count: terms.dueDays) of the month")
        guard let off = InvoiceNumber.money(terms.discount), off.num != 0 else { return due }
        let percent = AmountText.typed(terms.discount) + "%"
        return due + ", " + (terms.isDays ? say("\(percent) off within \(count: terms.discountDays) days") : say("\(percent) off until day \(count: terms.discountDays)"))
    }

    public func deleteTerms(_ id: Guid) async { await run { _ = try await $0.call(SaveTerms(id: id, terms: nil)) } }

    // MARK: Jobs

    public var jobs: [JobCard] { known[kind]?.jobs ?? [] }
    public func job(_ id: Guid?) -> JobCard? { known.values.lazy.flatMap(\.jobs).first { $0.id == id } }
    public func partnerName(_ id: Guid) -> String { partner(id)?.name ?? "" }

    @discardableResult
    public func saveJob(_ typed: JobCard) async -> Bool {
        let kind = kind
        var job = typed
        job.rate = AmountText.plain(typed.rate)
        return await run { [job] in _ = try await $0.call(SaveJob(id: job.id, kind: kind, job: job)) }
    }

    @discardableResult
    public func deleteJob(_ id: Guid) async -> Bool {
        let kind = kind
        return await run { _ = try await $0.call(SaveJob(id: id, kind: kind, job: nil)) }
    }

    /// For the customer who comes first, until another is chosen.
    public func newJob() -> JobCard? { partners.first(where: \.isActive).map { .init(id: ids.guid(), partnerId: $0.id, name: "") } }

    // MARK: Costs that customers pay for

    var costs: [ListBusiness.Cost] { known[.invoice]?.costs ?? [] }

    /// Every customer, and each of the jobs.
    func chargeChoices(with chosen: Guid?) -> [(id: Guid, name: String)] {
        let jobs = known[.invoice]?.jobs ?? []
        return (known[.invoice]?.partners ?? []).flatMap { customer -> [(id: Guid, name: String)] in
            let own = customer.isActive || customer.id == chosen ? [(id: customer.id, name: customer.card.name)] : []
            return own + jobs.filter { $0.partnerId == customer.id && ($0.isActive || $0.id == chosen) }.map { ($0.id, "\(customer.card.name), \($0.name)") }
        }
    }

    public func chargeName(_ one: Document) -> String? { one.chargeToId.flatMap { id in chargeChoices(with: id).first { $0.id == id }?.name } }

    // MARK: Paid ahead

    /// Who paid more than was open, and how much of it is left.
    public var ahead: [Row] {
        (known[kind]?.ahead ?? []).map { one in
            Row(
                id: one.partnerId, title: partners.first { $0.id == one.partnerId }?.card.name ?? say("No name"), subtitle: "",
                amount: AmountText.text(one.amount, currency: one.currency), isLate: false)
        }
    }

    /// "$30.00", when this one can be paid with it.
    public func ahead(for one: Document) -> String? {
        guard !one.isCreditNote, canPay(one) else { return nil }
        return known[kind(of: one.id)]?.ahead.first { $0.partnerId == one.partnerId && $0.currency == one.currency }.map { money($0.amount, one) }
    }

    public func useAhead(for id: Guid) async {
        let call = UseAhead(documentId: id, date: when.dayOf(clock.now()))
        await run { _ = try await $0.call(call) }
    }

    // MARK: Credit notes

    /// What a credit note can be taken off: whatever the same customer still has to pay.
    public func uses(of credit: Document) -> [Document] {
        guard credit.isCreditNote, canPay(credit) else { return [] }
        return open(kind(of: credit.id)).filter { $0.partnerId == credit.partnerId && $0.currency == credit.currency }
    }

    public func use(_ credit: Guid, for document: Guid) async {
        let call = UseCredit(creditId: credit, documentId: document, useId: ids.guid(), date: when.dayOf(clock.now()))
        await run { _ = try await $0.call(call) }
    }

    /// What lines come to, by the book's own rules. Nil while something is missing.
    func worked(_ lines: [SaveDocument.Line], in code: String? = nil, isCredit: Bool = false) -> WorkedLines? {
        try? WorkedLines(lines.map { line in
            guard let quantity = InvoiceNumber.money(line.quantity), let price = InvoiceNumber.money(line.price) else { throw MoneyError.invalidDecimal }
            return DocumentLine(
                day: "", text: "", quantity: isCredit ? quantity.negated() : quantity, price: price, account: nil, discount: try LocalBook.discount(line.discount),
                tax: line.tax.map { LineTax(table: $0.id, isIncluded: $0.isIncluded) })
        }, coins: Money.coins(of: code ?? currency)) { id in
            guard let found = known[kind]?.taxRates.first(where: { $0.id == id }) else { return nil }
            let parts = found.parts.compactMap { part -> TaxTableEntry? in
                guard let amount = InvoiceNumber.money(part.amount), let account = part.accountId else { return nil }
                return .init(accountGuid: account, type: part.isPercent ? .percent : .value, amount: amount)
            }
            return parts.count == found.parts.count ? TaxTable(guid: id, name: found.name, entries: parts) : nil
        }
    }

    /// "Texas (8.25%)"
    public func name(of rate: TaxRate) -> String {
        rate.parts.isEmpty ? rate.name : "\(rate.name) (\(rate.parts.map(text).joined(separator: " + ")))"
    }

    func text(_ part: TaxRate.Part) -> String {
        part.isPercent ? AmountText.typed(part.amount) + "%" : Amount(Self.padded(part.amount, currency)).map(money) ?? part.amount
    }

    private static func padded(_ text: String, _ code: String) -> String {
        InvoiceNumber.money(text).flatMap { try? $0.roundedHalfUp(toFraction: Money.parts(of: code)).written() } ?? text
    }

    /// "10% off", "Texas (8.25%)". Empty when there is neither.
    public func extras(_ line: ListBusiness.Line) -> [String] { extras(line.discount, line.tax) }

    func extras(_ discount: DiscountText?, _ tax: TaxChoice?) -> [String] {
        let off = discount.map { discount in
            say("\(text(TaxRate.Part(amount: discount.amount, isPercent: discount.isPercent, accountId: nil))) off")
        }
        let tax = tax.flatMap { tax in known.values.lazy.flatMap(\.taxRates).first { $0.id == tax.id } }.map(name)
        return [off, tax].compactMap(\.self)
    }

    public var partners: [ListBusiness.Partner] { known[kind]?.partners ?? [] }
    var ownCard: BusinessCard? { known.values.first?.own }
    /// How invoices look on paper.
    public var pageChoices: PageChoices { known.values.first?.page ?? .init() }
    func number(ofPartner id: Guid) -> String? { known.values.lazy.flatMap(\.partners).first { $0.id == id }?.number }
    func rate(_ id: Guid) -> TaxRate? { known.values.lazy.flatMap(\.taxRates).first { $0.id == id } }
    func partner(_ id: Guid) -> PartnerCard? { known.values.lazy.flatMap(\.partners).first { $0.id == id }?.card }
    public func document(_ id: Guid) -> Document? { known.values.lazy.flatMap(\.documents).first { $0.id == id } }
    public func kind(of id: Guid) -> BusinessKind {
        BusinessKind.allCases.first { known[$0]?.documents.contains { $0.id == id } == true } ?? .invoice
    }

    public var sections: [Section] {
        if isCash == true {
            // Unpaid ones are drafts to GnuCash, and just unpaid to anybody else.
            let paid = documents.filter { $0.posted != nil && Self.isZero($0.open) }.sorted { ($0.opened, Natural($0.number)) > ($1.opened, Natural($1.number)) }
            let unpaid = documents.filter { $0.posted == nil || !Self.isZero($0.open) }.sorted { ($0.opened, Natural($0.number)) < ($1.opened, Natural($1.number)) }
            return [(say("Not paid"), unpaid), (say("Paid"), paid)].compactMap { title, all in
                all.isEmpty ? nil : Section(title: title, rows: all.map(row))
            }
        }
        let open = documents.filter { $0.posted != nil && !Self.isZero($0.open) }
            .sorted { ($0.due ?? $0.opened, Natural($0.number)) < ($1.due ?? $1.opened, Natural($1.number)) }
        let drafts = documents.filter { $0.posted == nil }.sorted { ($0.opened, Natural($0.number)) > ($1.opened, Natural($1.number)) }
        let done = documents.filter { $0.posted != nil && Self.isZero($0.open) }.sorted { ($0.opened, Natural($0.number)) > ($1.opened, Natural($1.number)) }
        return [(say("Open", about: "invoices"), open), (say("Drafts"), drafts), (say("Paid"), done)].compactMap { title, all in
            all.isEmpty ? nil : Section(title: title, rows: all.map(row))
        }
    }

    private func row(_ one: Document) -> Row {
        let isOpen = !Self.isZero(one.open), isLate = isLate(one)
        let day = if isOpen, let due = one.due { isLate ? say("overdue since \(when.fullDay(due))") : say("due \(when.fullDay(due))") } else {
            when.fullDay(one.opened)
        }
        return Row(
            id: one.id, title: one.partnerName.isEmpty ? say("No name") : one.partnerName,
            subtitle: "\(Self.word(one, kind)) \(one.number), \(day)",
            amount: isOpen ? money(one.open, one) : one.total.map { money($0, one) } ?? "?", isLate: isLate)
    }

    public static func word(_ one: Document, _ kind: BusinessKind) -> String {
        one.isCreditNote ? say("Credit note") : kind.pick(say("Invoice"), say("Bill"), say("Expense voucher"))
    }

    public func money(_ amount: Amount, _ one: Document) -> String { AmountText.text(amount, currency: one.currency) }

    var currency: String { known[kind]?.currency ?? "USD" }

    /// In the book's own currency.
    func money(_ amount: Amount) -> String { AmountText.text(amount, currency: known[kind]?.currency ?? "USD") }

    public func dayText(_ day: Day) -> String { when.fullDay(day) }
    public var rules: BusinessRulesCard { known[kind]?.rules ?? .init() }
    /// On an invoice, as the book says it.
    func printedDay(_ day: Day) -> String { rules.dates == .local ? when.fullDay(day) : when.text(day, rules.dates, rules.pattern) }
    /// What the last day of this year looks like.
    public func sample(_ rules: BusinessRulesCard, _ style: CheckChoices.DateStyle) -> String {
        let day = Day("2026-12-31") ?? when.dayOf(clock.now())
        return style == .local ? when.fullDay(day) : when.text(day, style, rules.pattern)
    }

    public func sample(_ counter: BusinessRulesCard.Counter) -> String { NumberFormat(before: counter.before, digits: counter.digits, after: counter.after).text(counter.next) }
    /// The one for customers and vendors without their own.
    public var usualTax: TaxRate? { usualTax(kind) }
    func usualTax(_ kind: BusinessKind) -> TaxRate? { (kind == .invoice ? rules.customerTaxId : kind == .bill ? rules.vendorTaxId : nil).flatMap { id in taxRates.first { $0.id == id } } }
    public func accountName(_ id: Guid?) -> String? { id.flatMap(overview.account)?.name }

    private func text(_ money: Money, _ currency: String) -> String {
        (try? money.written()).flatMap(Amount.init).map { AmountText.text($0, currency: currency) } ?? ""
    }

    static func isZero(_ amount: Amount) -> Bool { (try? Money.parseExact(amount.rawValue).num == 0) ?? true }

    /// All that is open, in the currency of the book. What has no price is left out.
    static func worth(_ all: [Document]) -> Money? { sum(all.compactMap(\.worth)) }

    static func sum(_ amounts: [Amount]) -> Money? {
        try? amounts.reduce(Money.zero) { try Money.add($0, Money.parseExact($1.rawValue)) }
    }

    // MARK: Currencies

    /// The ones in the book first.
    public var currencies: [String] {
        let all = Locale.commonISOCurrencyCodes
        let used = Set(overview.overview?.accounts.filter { $0.isShares != true }.map(\.currency) ?? []).union(partners.compactMap(\.card.currency))
        return used.sorted() + all.filter { !used.contains($0) }
    }

    public func name(ofCurrency code: String) -> String {
        let name = when.locale.localizedString(forCurrencyCode: code) ?? ""
        return name.isEmpty || name == code ? code : "\(name) (\(code))"
    }

    /// Only until there is an invoice or a bill.
    public func canChangeCurrency(_ partner: Guid) -> Bool { !documents.contains { $0.partnerId == partner } }

    // MARK: Changing one

    /// True: an invoice is income once it is paid. False: on its own date. Nil: not said yet.
    public var isCash: Bool? { known[kind]?.isCash }

    public func setCash(_ isCash: Bool) async { await run { _ = try await $0.call(SetCashBasis(isCash: isCash)) } }

    /// What waits for money, for the one who looks at the bank's transactions.
    func open(_ kind: BusinessKind) -> [Document] {
        (known[kind]?.documents ?? []).filter { !$0.isCreditNote && !Self.isZero($0.open) && !$0.open.rawValue.hasPrefix("-") }
            .sorted { ($0.opened, Natural($0.number)) < ($1.opened, Natural($1.number)) }
    }

    /// On the cash basis, only a payment posts one, unless there is nothing left to pay: then a card has paid it all.
    public func canPost(_ one: Document) -> Bool {
        (isCash != true || (one.card != nil && Self.isZero(one.open))) && one.posted == nil && one.canEdit && !one.lines.isEmpty
    }

    /// Vouchers show up once there is one, or an employee.
    public var kinds: [BusinessKind] {
        BusinessKind.allCases.filter { $0 != .voucher || kind == .voucher || known[.voucher].map { !$0.partners.isEmpty } == true }
    }

    /// The cards that an employee can have.
    public var cards: [(id: Guid, name: String)] {
        (overview.overview?.accounts ?? []).filter { $0.type == "CREDIT" && !$0.placeholder }.map { ($0.id, $0.name) }
    }

    /// Money for an invoice, or money given back for a credit note.
    public func canPay(_ one: Document) -> Bool { !Self.isZero(one.open) && one.isCreditNote == one.open.rawValue.hasPrefix("-") }

    /// Without the minus of a credit note, whose name says it.
    public func openText(_ one: Document) -> String {
        let text = one.open.rawValue
        return money(one.isCreditNote && text.hasPrefix("-") ? Amount(String(text.dropFirst())) ?? one.open : one.open, one)
    }

    /// Its own date, and when it is due, or thirty days on.
    public func postingDays(_ one: Document) -> (day: Date, due: Date) {
        let day = when.date(of: one.opened) ?? clock.now()
        if kind(of: one.id) == .voucher { return (day, day) }
        return (day, one.due.flatMap(when.date) ?? day.addingTimeInterval(30 * 86_400))
    }

    public func post(_ id: Guid, on day: Date, due: Date) async {
        await move(id, .post(on: when.dayOf(day), due: when.dayOf(max(day, due))))
    }

    /// Of every kind, the newest first. "Invoice 1001, Example Client"
    var linked: [(id: Guid, title: String, link: String)] {
        let all = BusinessKind.allCases.flatMap { kind in (known[kind]?.documents ?? []).filter { !$0.link.isEmpty }.map { (kind: kind, one: $0) } }
        return all.sorted { $0.one.opened > $1.one.opened }.map { kind, one in
            let name = one.isCreditNote ? say("Credit note \(one.number)")
                : kind.pick(say("Invoice \(one.number)"), say("Bill \(one.number)"), say("Expense voucher \(one.number)"))
            return (one.id, [name, one.partnerName].filter { !$0.isEmpty }.joined(separator: ", "), one.link)
        }
    }

    /// The page on the web that it is linked to.
    public func page(_ one: Document) -> URL? { BookTransaction.page(one.link) }
    /// A file that desktop GnuCash knows, by its name. The phone cannot open it.
    public func linkedFile(_ one: Document) -> String? { BookTransaction.linkedFile(one.link) }
    public func link(_ id: Guid, to address: String) async { await run { _ = try await $0.call(LinkDocument(id: id, link: address)) } }

    public func unpost(_ id: Guid) async { await move(id, .unpost) }
    public func delete(_ id: Guid) async { await move(id, .delete) }

    public func takeBack(payment id: Guid) async { await run { _ = try await $0.call(TakeBackPayment(paymentId: id)) } }

    public func savePartner(_ id: Guid, _ text: PartnerText) async {
        let card = text.card
        await run { _ = try await $0.call(SavePartner(id: id, card: card, terms: TermsChoice(text.terms))) }
    }
    public func deleteTax(_ id: Guid) async { await run { _ = try await $0.call(SaveTaxRate(id: id, title: "", parts: nil)) } }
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
    /// For new invoices.
    public var terms: Guid?
    /// Of an employee.
    public var cardAccount: Guid?
    public var currency: String?
    public var fax = "", shipName = "", shipAddress = ""
    /// As typed: in percent, and in money.
    public var discount = "", creditLimit = ""
    public var tax: Guid?
    public var includesTax = false
    public var isUntaxed = false
    /// Of an employee.
    public var rate = "", hours = ""
    private let hasExtras: Bool

    public init(_ partner: ListBusiness.Partner) {
        let card = partner.card
        (name, contact, phone, email, notes) = (card.name, card.contact, card.phone, card.email, card.notes)
        address = card.address.joined(separator: "\n")
        terms = partner.termsId
        (cardAccount, currency) = (card.cardAccountId, card.currency)
        hasExtras = card.extras != nil
        (rate, hours) = (AmountText.typed(card.rate ?? ""), AmountText.typed(card.hours ?? ""))
        if let extras = card.extras {
            (fax, shipName, shipAddress) = (extras.fax, extras.shipName, extras.shipAddress.joined(separator: "\n"))
            (discount, creditLimit, tax, includesTax) = (AmountText.typed(extras.discount), AmountText.typed(extras.creditLimit), extras.taxId, extras.includesTax)
            isUntaxed = extras.isUntaxed
        }
    }

    /// Numbers that are none would be lost without a word.
    public var isComplete: Bool { [discount, creditLimit, rate, hours].allSatisfy { $0.allSatisfy(\.isWhitespace) || InvoiceNumber.money(AmountText.plain($0)).map { $0.num >= 0 } == true } }

    private static func lines(_ address: String) -> [String] { address.split(separator: "\n", maxSplits: 3).map { String($0).replacing("\n", with: ", ") } }

    var card: PartnerCard {
        PartnerCard(
            name: name, contact: contact, address: Self.lines(address),
            phone: phone, email: email, notes: notes, cardAccountId: cardAccount, currency: currency,
            extras: hasExtras ? PartnerExtrasCard(
                fax: fax, shipName: shipName, shipAddress: Self.lines(shipAddress), discount: AmountText.plain(discount), creditLimit: AmountText.plain(creditLimit),
                taxId: tax, includesTax: tax != nil && includesTax, isUntaxed: tax == nil && isUntaxed) : nil,
            rate: hasExtras ? nil : AmountText.plain(rate), hours: hasExtras ? nil : AmountText.plain(hours))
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
    /// Empty for none.
    public var discount = ""
    public var isPercent = true
    public var order = DiscountText.Order.beforeTax
    public var tax: Guid?
    public var isTaxIncluded = false
    /// With the card of the business, and not by the employee.
    /// The customer pays for it.
    public var isCharged = true
    /// It comes from a bill or voucher, which says what it is and how much of it.
    public var isShared = false
    /// "Hours", or whatever stands for the unit.
    var action = ""
    public var isByCard = false {
        // GnuCash takes the tax of such a line for paid by the employee, who would get it back.
        didSet { if isByCard { tax = nil } }
    }
}

/// A new draft, or one that is changed.
@MainActor
@Observable
public final class DocumentFormModel: Identifiable {
    public let kind: BusinessKind
    public let isNew: Bool
    public let isCreditNote: Bool
    public private(set) var isSaved = false
    public var partner: Guid? {
        didSet {
            // A new one gets those of its customer.
            if isNew, partner != oldValue { terms = business.partners.first { $0.id == partner }?.termsId }
            guard partner != oldValue else { return }
            job = nil
            // Those costs were another customer's.
            lines.removeAll(where: \.isShared)
            // What is usual for this customer, in lines that nobody has touched.
            if lines.allSatisfy(isEmpty) { lines = [] }
            if lines.isEmpty { addLine() }
        }
    }
    /// The customer, or the job, who pays for this bill or voucher.
    public var chargeTo: Guid?
    public var chargeChoices: [(id: Guid, name: String)] { kind == .invoice ? [] : business.chargeChoices(with: chargeTo) }

    /// What the customer still has to pay of bills and vouchers.
    public var costs: [ListBusiness.Cost] {
        guard kind == .invoice, !isCreditNote else { return [] }
        return business.costs.filter { cost in cost.partnerId == partner && (job == nil || cost.jobId == nil || cost.jobId == job) && !lines.contains { $0.known == cost.id } }
    }

    public func addCosts() {
        let account = lines.last?.account, new = costs.map { cost in
            DocumentFormLine(
                id: business.ids.guid(), known: cost.id, date: cost.date, text: cost.text, quantity: AmountText.typed(cost.quantity),
                price: AmountText.typed(cost.price), account: account, isShared: true)
        }
        guard !new.isEmpty else { return }
        lines.removeAll(where: isEmpty)
        lines += new
    }

    /// One of the customer's.
    public var job: Guid? {
        didSet {
            // The customer's own order number, say, unless something else stands there.
            if job != oldValue, reference.isEmpty || reference == business.job(oldValue)?.reference { reference = business.job(job)?.reference ?? "" }
            // What an hour costs, in the line that nobody has touched.
            if job != oldValue, isNew, lines.count == 1, lines[0].text.isEmpty, lines[0].price == AmountText.typed(business.job(oldValue)?.rate ?? "") {
                lines[0].price = AmountText.typed(business.job(job)?.rate ?? "")
            }
        }
    }
    /// Those to choose from. One that is done stays with what it has.
    /// The name of the card that this employee has. Without one, everything is paid back.
    public var card: String? { business.partners.first { $0.id == partner }?.card.cardAccountId.flatMap(business.accountName) }
    public var jobs: [JobCard] { business.jobs.filter { $0.partnerId == partner && ($0.isActive || $0.id == job) } }
    public var terms: Guid?
    /// Typed instead of chosen: someone new.
    public var newName = ""
    /// Of someone new.
    public var newCurrency: String
    public var currencies: [String] { business.currencies }
    public func name(ofCurrency code: String) -> String { business.name(ofCurrency: code) }
    /// What the lines are in.
    var currency: String { old?.currency ?? partner.flatMap { id in business.partners.first { $0.id == id }?.card.currency } ?? newCurrency }
    private let old: BusinessModel.Document?
    public var number = ""
    public var opened: Date
    /// A month after its date, until somebody says otherwise.
    public var due: Date {
        // An employee waits for nothing.
        get { kind == .voucher ? opened : termsDue ?? max(chosenDue ?? opened.addingTimeInterval(30 * 86_400), opened) }
        set { chosenDue = newValue }
    }
    private var chosenDue: Date?
    /// Set when terms say it.
    public var termsDue: Date? {
        business.terms(terms).flatMap { LocalBook.due(business.when.dayOf(opened), $0) }.flatMap(business.when.date)
    }
    public var dueText: String { business.dayText(business.when.dayOf(due)) }
    public var allTerms: [PaymentTerms] { business.terms + [business.terms(terms)].compactMap(\.self).filter(\.isHidden) }
    public func newTerms() -> TermsFormModel { TermsFormModel(business) }
    public var reference = ""
    public var notes = ""
    public var lines: [DocumentFormLine]
    private let documentId: Guid
    /// Of the one that this is a copy of.
    private var link = ""
    private let business: BusinessModel

    public init(_ business: BusinessModel, editing old: BusinessModel.Document? = nil, isCreditNote: Bool = false) {
        self.business = business
        self.old = old
        newCurrency = business.currency
        self.isCreditNote = old?.isCreditNote ?? isCreditNote
        terms = old?.termsId
        kind = old.map { business.kind(of: $0.id) } ?? business.kind
        isNew = old == nil
        documentId = old?.id ?? business.ids.guid()
        partner = old?.partnerId
        number = old?.number ?? ""
        opened = old.flatMap { business.when.date(of: $0.opened) } ?? business.clock.now()
        chosenDue = old?.due.flatMap { business.when.date(of: $0) }
        job = old?.jobId
        chargeTo = old?.chargeToId
        reference = old?.reference ?? ""
        notes = old?.notes ?? ""
        lines = old?.lines.map { line in
            DocumentFormLine(
                id: line.id ?? business.ids.guid(), known: line.id, date: line.date, text: line.text, quantity: AmountText.typed(line.quantity),
                price: AmountText.typed(line.price), account: line.accountId, discount: line.discount.map { AmountText.typed($0.amount) } ?? "",
                isPercent: line.discount?.isPercent ?? true, order: line.discount?.order ?? .beforeTax, tax: line.tax?.id,
                isTaxIncluded: line.tax?.isIncluded ?? false,
                isCharged: line.isCharged || old?.chargeToId == nil, isShared: line.isShared, action: line.action, isByCard: line.isByCard)
        } ?? []
        if lines.isEmpty { addLine() }
    }

    /// A new draft of today that is like another one, for the same customer or vendor.
    public init(_ business: BusinessModel, copying other: BusinessModel.Document) {
        self.business = business
        old = nil
        (kind, isNew, isCreditNote) = (business.kind(of: other.id), true, other.isCreditNote)
        (documentId, newCurrency, opened) = (business.ids.guid(), other.currency, business.clock.now())
        (partner, job, terms, chargeTo) = (other.partnerId, other.jobId, other.termsId, other.chargeToId)
        (reference, notes, link) = (other.reference, other.notes, other.link)
        lines = other.lines.map { line in
            DocumentFormLine(
                id: business.ids.guid(), known: nil, date: nil, text: line.text, quantity: AmountText.typed(line.quantity),
                price: AmountText.typed(line.price), account: line.accountId, discount: line.discount.map { AmountText.typed($0.amount) } ?? "",
                isPercent: line.discount?.isPercent ?? true, order: line.discount?.order ?? .beforeTax, tax: line.tax?.id,
                isTaxIncluded: line.tax?.isIncluded ?? false, isCharged: line.isCharged || other.chargeToId == nil, action: line.action, isByCard: line.isByCard)
        }
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var partners: [ListBusiness.Partner] { business.partners.filter { $0.isActive || $0.id == partner } }
    public var problem: String? { business.problem }
    public var isWorking: Bool { business.isWorking }

    /// GnuCash sorts lines by their day first, so one can only change places with another of the same day.
    public func canMove(_ id: Guid, by step: Int) -> Bool {
        guard let place = lines.firstIndex(where: { $0.id == id }), lines.indices.contains(place + step) else { return false }
        let day = business.when.dayOf(opened)
        return (lines[place].date ?? day) == (lines[place + step].date ?? day)
    }

    public func move(_ id: Guid, by step: Int) {
        guard canMove(id, by: step), let place = lines.firstIndex(where: { $0.id == id }) else { return }
        lines.swapAt(place, place + step)
    }

    /// The next line is most often for the same thing.
    public func addLine() {
        let habit = lines.last?.account ?? business.documents.sorted { $0.opened > $1.opened }.lazy.flatMap(\.lines).compactMap(\.accountId).first
        let last = lines.last, usual = isNew && last == nil ? business.partners.first { $0.id == partner }?.card.extras : nil
        // A tax that is gone or hidden is none.
        let own = usual?.taxId.flatMap { id in taxRates.first { $0.id == id }?.id }
        let tax = own ?? (isNew && last == nil && usual?.isUntaxed != true ? business.usualTax(kind)?.id : nil)
        let discount = business.partners.first { $0.id == partner }?.card.extras?.discount ?? ""
        lines.append(DocumentFormLine(
            id: business.ids.guid(), known: nil, date: nil, price: AmountText.typed(business.job(job)?.rate ?? ""), account: habit, discount: kind == .invoice ? AmountText.typed(discount) : "", tax: last?.tax ?? tax,
            isTaxIncluded: last?.isTaxIncluded ?? (own != nil && usual?.includesTax == true)))
    }

    /// Income for an invoice, expenses for a bill.
    public func categories(search: String) -> CategoryList {
        guard let book = business.overview.overview else { return CategoryList(nothing: ()) }
        let isMixed = currency != book.book.currency || book.accounts.contains { $0.isShares != true && $0.currency != book.book.currency }
        return kind == .invoice ? .earning(book, search: search, anyCurrency: isMixed) : .spending(book, search: search, anyCurrency: isMixed)
    }

    public func accountName(_ id: Guid?) -> String? { id.flatMap(business.overview.account)?.name }

    private func isEmpty(_ line: DocumentFormLine) -> Bool {
        line.text.isEmpty && (line.price.isEmpty || line.quantity == "1" && line.price == AmountText.typed(business.job(job)?.rate ?? ""))
    }

    private func call(_ line: DocumentFormLine) -> SaveDocument.Line {
        let off = line.discount.trimmingCharacters(in: .whitespaces)
        return .init(
            id: line.known, date: line.date ?? business.when.dayOf(opened), text: line.text, action: line.action, quantity: AmountText.plain(line.quantity),
            price: AmountText.plain(line.price), accountId: line.account,
            discount: off.isEmpty || kind != .invoice ? nil : .init(amount: AmountText.plain(off), isPercent: line.isPercent, order: line.order),
            tax: line.tax.map { .init(id: $0, isIncluded: line.isTaxIncluded) }, isByCard: line.isByCard,
            isCharged: chargeTo != nil && line.isCharged)
    }

    private var worked: WorkedLines? {
        let filled = lines.filter { !isEmpty($0) }
        return filled.isEmpty ? nil : business.worked(filled.map(call), in: currency, isCredit: isCreditNote)
    }

    public var total: String? { worked.flatMap { text(isCreditNote ? $0.total.negated() : $0.total) } }

    /// What the taxes add, for whoever has them.
    public var taxText: String? {
        guard let worked, !worked.taxes.isEmpty else { return nil }
        return (try? worked.taxes.reduce(Money.zero) { try Money.add($0, $1.amount) }).flatMap { text(isCreditNote ? $0.negated() : $0) }
    }

    /// The ones to choose from. A draft can have one of its own.
    public var taxRates: [TaxRate] { business.taxRates }
    public func name(of rate: TaxRate) -> String { business.name(of: rate) }

    /// "10% off, Texas (8.25%)", for a line whose details are folded away.
    public func extras(_ line: DocumentFormLine) -> String {
        business.extras(call(line).discount, call(line).tax).joined(separator: ", ")
    }

    public func newTax() -> TaxFormModel { TaxFormModel(business) }

    private func text(_ money: Money) -> String? { (try? money.written()).flatMap(Amount.init).map { AmountText.text($0, currency: currency) } }

    public var canSave: Bool {
        !isWorking && (partner != nil || !newName.trimmingCharacters(in: .whitespaces).isEmpty)
            && (lines.allSatisfy(isEmpty) || worked != nil)
    }

    public func save() async {
        guard canSave else { return }
        let day = business.when.dayOf(opened)
        let choice: PartnerChoice = partner.map { .known($0) } ?? .new(PartnerCard(name: newName, currency: newCurrency), number: "")
        let call = SaveDocument(
            kind: kind, id: documentId, partner: choice, number: number, opened: day, due: business.when.dayOf(due), reference: reference,
            notes: notes,
            lines: lines.filter { !isEmpty($0) }.map(call), terms: TermsChoice(terms), isCreditNote: isCreditNote, job: JobChoice(job),
            chargeTo: kind == .invoice ? nil : ChargeChoice(chargeTo))
        let link = link
        isSaved = await business.run {
            let done = try await $0.call(call)
            if BookTransaction.page(link) != nil { _ = try await $0.call(LinkDocument(id: done.id, link: link)) }
        }
    }
}

/// Payment terms, new or changed.
@MainActor
@Observable
public final class TermsFormModel: Identifiable {
    public let termsId: Guid
    public let isNew: Bool
    public private(set) var isSaved = false
    public var name: String
    public var isDays: Bool
    public var days: String
    public var cutoff: String
    public var discount: String
    public var discountDays: String
    private let business: BusinessModel

    public init(_ business: BusinessModel, editing old: PaymentTerms? = nil) {
        self.business = business
        isNew = old == nil
        termsId = old?.id ?? business.ids.guid()
        name = old?.name ?? ""
        isDays = old?.isDays ?? true
        days = old.map { String($0.dueDays) } ?? ""
        cutoff = old.map { String($0.cutoffDay) } ?? "0"
        discount = old.flatMap { InvoiceNumber.money($0.discount)?.num == 0 ? nil : AmountText.typed($0.discount) } ?? ""
        discountDays = old.flatMap { $0.discountDays == 0 ? nil : String($0.discountDays) } ?? ""
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
    public var problem: String? { business.problem }
    public var isWorking: Bool { business.isWorking }

    private func number(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? 0 : Int(text)
    }

    public var canSave: Bool {
        !isWorking && !name.trimmingCharacters(in: .whitespaces).isEmpty && Int(days) != nil && number(cutoff) != nil && number(discountDays) != nil
    }

    public func save() async {
        guard canSave, let due = Int(days), let cutoff = number(cutoff), let early = number(discountDays) else { return }
        let terms = PaymentTerms(
            id: termsId, name: name, isDays: isDays, dueDays: due, cutoffDay: cutoff, discountDays: early, discount: AmountText.plain(discount))
        isSaved = await business.run { _ = try await $0.call(SaveTerms(id: termsId, terms: terms)) }
    }

    public func delete() async {
        await business.deleteTerms(termsId)
        isSaved = business.problem == nil
    }
}

/// A sales tax, new or changed.
@MainActor
@Observable
public final class TaxFormModel: Identifiable {
    public struct Part: Equatable, Identifiable, Sendable {
        public let id: Guid
        public var amount = ""
        public var isPercent = true
        /// Nil for an account that the app chooses or makes.
        public var account: Guid?
    }

    public let taxId: Guid
    public let isNew: Bool
    public private(set) var isSaved = false
    public var name: String
    public var parts: [Part]
    private let business: BusinessModel

    public init(_ business: BusinessModel, editing old: TaxRate? = nil) {
        self.business = business
        isNew = old == nil
        taxId = old?.id ?? business.ids.guid()
        name = old?.name ?? say("Sales tax")
        parts = old?.parts.map {
            Part(id: business.ids.guid(), amount: AmountText.typed($0.amount), isPercent: $0.isPercent, account: $0.accountId)
        } ?? [Part(id: business.ids.guid())]
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
    public var problem: String? { business.problem }
    public var isWorking: Bool { business.isWorking }

    /// Where it can wait until it is paid.
    public var accounts: [Overview.Account] {
        guard let book = business.overview.overview else { return [] }
        return book.accounts.filter { $0.type == "LIABILITY" && !$0.placeholder && $0.currency == book.book.currency }
    }

    public func addPart() { parts.append(Part(id: business.ids.guid(), account: parts.last?.account)) }

    public var canSave: Bool {
        !isWorking && !name.trimmingCharacters(in: .whitespaces).isEmpty && !parts.isEmpty
            && parts.allSatisfy { InvoiceNumber.money(AmountText.plain($0.amount)) != nil }
    }

    public func save() async {
        guard canSave else { return }
        let call = SaveTaxRate(
            id: taxId, title: name,
            parts: parts.map { .init(amount: AmountText.plain($0.amount), isPercent: $0.isPercent, accountId: $0.account) })
        isSaved = await business.run { _ = try await $0.call(call) }
    }

    public func delete() async {
        await business.deleteTax(taxId)
        isSaved = business.problem == nil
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
    public var keepsRest = false
    /// What went into the account or out of it, when that is in another currency. Empty for what it comes to at the price of the day.
    public var paid = ""
    private var rates: [String: Money] = [:]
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
        let mine = accounts.filter { business.overview.account($0.id)?.currency == document.currency }
        account = accounts.first { $0.name == last }?.id ?? mine.first?.id ?? accounts.first?.id
    }

    /// Nil when the account is in the currency of the invoice.
    public var otherCurrency: String? { account.flatMap(business.overview.account).flatMap { $0.currency == document.currency ? nil : $0.currency } }

    /// Changes when another rate has to be looked up.
    public var rateKey: String { otherCurrency.map { "\($0)@\(business.when.dayOf(date).rawValue)" } ?? "" }

    public func loadRate() async {
        let key = rateKey
        guard let otherCurrency, rates[key] == nil,
              let found = try? await business.tools.call(GetRate(from: document.currency, to: otherCurrency, day: business.when.dayOf(date))),
              let num = found.num, let denom = found.denom, let rate = try? Money(num: num, denom: denom) else { return }
        rates[key] = rate
    }

    /// At the price of the day. A zero when there is none.
    public var suggestion: String {
        guard let otherCurrency, let rate = rates[rateKey], let typed = NewReceiptModel.amount(from: amount, in: document.currency).flatMap({ try? Money.parseExact($0.rawValue) }) else { return AmountText.zero }
        let coins = Money.coins(of: otherCurrency)
        return (try? Money.multiply(typed, rate).rounded(toFraction: coins).formatted(fraction: coins)).map { AmountText.typed($0) } ?? AmountText.zero(in: otherCurrency)
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
    public var problem: String? { business.problem }
    public var isWorking: Bool { business.isWorking }
    public var open: String { business.openText(document) }
    /// The other way round for a credit note.
    public var comesIn: Bool { (kind == .invoice) != document.isCreditNote }

    public var accounts: [CategoryList.Row] {
        guard let book = business.overview.overview else { return [] }
        return CategoryList.receiving(book, search: "", anyCurrency: true).sections.filter { $0.title != say("Other") }.flatMap(\.rows)
            .filter { !LocalBook.isUnplaced($0.name) }
    }

    /// "$30.00", when it is more than is open.
    public var rest: String? {
        guard !document.isCreditNote, let typed = NewReceiptModel.amount(from: amount, in: document.currency).flatMap({ try? Money.parseExact($0.rawValue) }),
              let open = try? Money.parseExact(document.open.rawValue), let rest = try? Money.subtract(typed, open), rest.num > 0 else { return nil }
        return (try? rest.written()).flatMap(Amount.init).map { business.money($0, document) }
    }

    /// Looks for a payment that came with the bank's transactions, so that it is not entered twice.
    public func load() async {
        known = (try? await business.tools.call(ListPossiblePayments(documentId: document.id)).items) ?? []
    }

    public func title(_ item: ListPossiblePayments.Item) -> String { item.description.isEmpty ? say("No description") : item.description }
    public func detail(_ item: ListPossiblePayments.Item) -> String {
        [business.dayText(item.date), business.accountName(item.accountId)].compactMap(\.self).joined(separator: ", ")
    }
    public func amount(_ item: ListPossiblePayments.Item) -> String { business.money(item.amount, document) }

    public var canSave: Bool {
        !isWorking && (existing != nil || (account != nil && NewReceiptModel.amount(from: amount, in: document.currency) != nil && (otherCurrency == nil || typedPaid != nil || rates[rateKey] != nil)))
    }

    private var typedPaid: Amount? { otherCurrency.flatMap { NewReceiptModel.amount(from: paid, in: $0) } }

    public func save() async {
        if let item = known.first(where: { $0.id == existing }) {
            let call = PayDocument(
                id: document.id, paymentId: paymentId, amount: item.amount, date: item.date, accountId: item.accountId, existing: item.id)
            isSaved = await business.run { _ = try await $0.call(call) }
            return
        }
        guard canSave, let account, let amount = NewReceiptModel.amount(from: amount, in: document.currency) else { return }
        let call = PayDocument(
            id: document.id, paymentId: paymentId, amount: amount, date: business.when.dayOf(date), accountId: account, number: number,
            memo: memo, keepsRest: keepsRest && rest != nil, paid: typedPaid)
        isSaved = await business.run { _ = try await $0.call(call) }
    }
}

/// "A9" comes before "A10", as people count.
struct Natural: Comparable {
    let text: String

    init(_ text: String) { self.text = text }

    static func < (one: Natural, other: Natural) -> Bool { one.text.localizedStandardCompare(other.text) == .orderedAscending }
}
