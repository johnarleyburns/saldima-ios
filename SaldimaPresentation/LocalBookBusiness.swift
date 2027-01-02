// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Customers, vendors, invoices and bills.
extension LocalBook {
    func business(_ kind: BusinessKind) async throws -> ListBusiness.Reply {
        let store = try opened().store
        let currency = try await currency(of: store)
        let partners = try await store.partners(kind)
        let all = try await store.documents(), documents = all.filter { $0.kind == kind }
        let isCash = try await store.isCashBasis()
        let taxes = try await store.taxTables().map(Self.shown), terms = try await store.billTerms().map(Self.shown)
        let own = Self.card(try await store.ownBusiness()), page = try pageChoices(), rules = Self.card(try await store.businessRules())
        guard !partners.isEmpty || !documents.isEmpty else {
            return .init(currency: currency, documents: [], partners: [], isCash: isCash, taxRates: taxes, terms: terms, own: own, page: page, rules: rules)
        }
        let names = Dictionary(uniqueKeysWithValues: partners.map { ($0.id, $0.fields.name) })
        let accounts = Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account.name) })
        let rates = try await store.currencyTable(), today = when.dayOf(clock.now()).rawValue
        let shown = try documents.compactMap { found in
            try Self.shown(found, among: all, partner: names[found.partner] ?? "", accounts, isCash: isCash == true) {
                try found.currency == currency ? $0 : rates.worth(of: $0, in: found.currency, as: currency, on: today)
            }
        }
        return .init(
            currency: currency, documents: shown,
            partners: partners.map { .init(id: $0.id, number: $0.number, card: Self.card($0.fields, $0.currency), isActive: $0.fields.isActive, termsId: $0.terms) },
            isCash: isCash, taxRates: taxes, terms: terms,
            ahead: try await store.ahead().filter { $0.kind == kind }.map { .init(partnerId: $0.partner, amount: try Self.cents($0.amount), currency: $0.currency) }, own: own,
            jobs: try await store.jobs().filter { $0.kind == kind }.map {
                .init(id: $0.id, partnerId: $0.partner, name: $0.name, reference: $0.reference, number: $0.number, isActive: $0.isActive, rate: $0.rate.num == 0 ? "" : Self.plain($0.rate) ?? "")
            }, costs: kind == .invoice ? try await store.costs().compactMap(Self.shown) : [], page: page, rules: rules)
    }

    func saveJob(_ call: SaveJob) async throws -> BusinessDone {
        let store = try opened().store
        let all = try await store.jobs()
        let number = Self.short(call.job?.number ?? "")
        guard number.isEmpty || !all.contains(where: { $0.number == number && $0.id != call.id }) else {
            throw Self.invalid(say("There is another job with the number \(number)."))
        }
        if let rate = call.job?.rate, !rate.allSatisfy(\.isWhitespace), InvoiceNumber.money(rate).map({ $0.num >= 0 }) != true { throw Self.invalid(say("Enter a number above zero.")) }
        try await checked {
            guard let job = call.job else { return try await store.deleteJob(call.id) }
            try await store.saveJob(.init(
                id: call.id, kind: call.kind, partner: job.partnerId, number: number, name: Self.short(job.name), reference: Self.short(job.reference),
                isActive: job.isActive, rate: InvoiceNumber.money(job.rate)?.normalized() ?? .zero))
        }
        return .init(id: call.id)
    }

    func saveBusinessCard(_ card: BusinessCard) async throws -> SaveBusinessCard.Reply {
        let store = try opened().store
        var card = card
        for part in [\BusinessCard.name, \.contact, \.phone, \.fax, \.email, \.website, \.taxNumber] { card[keyPath: part] = Self.short(card[keyPath: part]) }
        card.address = card.address.split(separator: "\n").map { Self.short(String($0)) }.filter { !$0.isEmpty }.joined(separator: "\n")
        let parts = Self.parts(card)
        try await saving { try await store.setOwnBusiness(parts) }
        return .init()
    }

    private static let datePatterns: [(style: CheckChoices.DateStyle, name: String, pattern: String)] = [
        (.american, "us", "%m/%d/%Y"), (.british, "uk", "%d/%m/%Y"), (.european, "ce", "%d.%m.%Y"), (.iso, "iso", "%Y-%m-%d"),
    ]

    private static func card(_ rules: BusinessRules) -> BusinessRulesCard {
        var card = BusinessRulesCard(customerTaxId: rules.customerTax, vendorTaxId: rules.vendorTax)
        if let dates = rules.dates {
            card.dates = dates.pattern == "%x" ? .local : datePatterns.first { $0.pattern == dates.pattern }?.style ?? .pattern
            if card.dates == .pattern { card.pattern = dates.pattern }
        }
        card.counters = BusinessRulesCard.Count.allCases.compactMap { count in
            rules.counters[counter(count)].map { .init(id: count, next: $0.next, before: $0.format.before, digits: $0.format.digits, after: $0.format.after) }
        }
        return card
    }

    private static func counter(_ count: BusinessRulesCard.Count) -> BookCounter {
        switch count {
        case .invoice: .invoice
        case .bill: .bill
        case .voucher: .voucher
        case .customer: .customer
        case .vendor: .vendor
        case .employee: .employee
        case .job: .job
        }
    }

    func saveBusinessRules(_ card: BusinessRulesCard) async throws -> SaveBusinessRules.Reply {
        let store = try opened().store
        var rules = try await store.businessRules()
        let old = Self.card(rules)
        (rules.customerTax, rules.vendorTax) = (card.customerTaxId, card.vendorTaxId)
        // What nobody touched stays as it is written.
        if card.dates != old.dates || card.dates == .pattern && card.pattern != old.pattern {
            let pattern = String(card.pattern.prefix(60))
            rules.dates = card.dates == .pattern ? ("custom", pattern) : Self.datePatterns.first { $0.style == card.dates }.map { ($0.name, $0.pattern) }
            guard card.dates != .pattern || pattern.contains("%") else { throw Self.invalid(say("Write how the date looks, such as %d %B %Y.")) }
        }
        for new in card.counters where !old.counters.contains(new) {
            guard (1...999_999_999_999).contains(new.next), (0...12).contains(new.digits) else { throw Self.invalid(say("Enter a number above zero.")) }
            rules.counters[Self.counter(new.id)] = .init(next: new.next, format: .init(before: String(new.before.prefix(40)), digits: new.digits, after: String(new.after.prefix(40))))
        }
        let all = rules
        try await checked { try await store.setBusinessRules(all) }
        return .init()
    }

    private func pageChoices() throws -> PageChoices {
        try books.page(of: opened().id).flatMap { try? JSONDecoder().decode(PageChoices.self, from: $0) } ?? .init()
    }

    func savePage(_ page: PageChoices) async throws -> SavePageChoices.Reply {
        var page = page
        for part in [\PageChoices.title, \.payable, \.contact] { page[keyPath: part] = Self.short(page[keyPath: part]) }
        guard (page.logo?.count ?? 0) <= 2_000_000 else { throw Self.invalid(say("This picture is too large.")) }
        page.logoHeight = page.logo == nil ? nil : page.logoHeight.map { min(max($0, 20), 200) }
        page.closing = String(page.closing.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        if var look = page.reports {
            for part in [\ReportLook.madeBy, \.madeFor] { look[keyPath: part] = Self.short(look[keyPath: part]) }
            look.closing = String(look.closing.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
            page.reports = look
        }
        if var more = page.more {
            more.words = more.words.mapValues(Self.short).filter { !$0.value.isEmpty }
            more.received = String(more.received.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
            page.more = more == .init() ? nil : more
        }
        let id = try opened().id, data = try JSONEncoder().encode(page)
        try await saving { try books.savePage(data, of: id) }
        return .init()
    }

    private static func card(_ parts: [OwnBusinessPart: String]) -> BusinessCard {
        .init(
            name: parts[.name] ?? "", address: parts[.address] ?? "", contact: parts[.contact] ?? "", phone: parts[.phone] ?? "",
            fax: parts[.fax] ?? "", email: parts[.email] ?? "", website: parts[.website] ?? "", taxNumber: parts[.taxNumber] ?? "")
    }

    private static func parts(_ card: BusinessCard) -> [OwnBusinessPart: String] {
        [
            .name: card.name, .address: card.address, .contact: card.contact, .phone: card.phone, .fax: card.fax, .email: card.email,
            .website: card.website, .taxNumber: card.taxNumber,
        ]
    }

    private static func shown(_ cost: BookStore.Cost) -> ListBusiness.Cost? {
        guard let id = cost.line.guid, let day = Day(cost.line.day), let quantity = plain(cost.line.quantity), let price = plain(cost.line.price) else { return nil }
        return .init(id: id, partnerId: cost.customer, jobId: cost.job, date: day, text: cost.line.text, quantity: quantity, price: price)
    }

    private static func shown(_ table: TaxTable) -> TaxRate {
        .init(
            id: table.guid, name: table.name,
            parts: table.entries.map { .init(amount: plain($0.amount) ?? "?", isPercent: $0.type == .percent, accountId: $0.accountGuid) },
            isHidden: table.invisible)
    }

    private static func shown(_ terms: BillTerm) -> PaymentTerms {
        .init(
            id: terms.guid, name: terms.name, isDays: terms.type == .days, dueDays: terms.dueDays, cutoffDay: terms.cutoffDay ?? 0,
            discountDays: terms.discountDays, discount: plain(terms.discount) ?? "?", isHidden: terms.invisible)
    }

    /// The last day to pay something of this day.
    static func due(_ day: Day, _ terms: PaymentTerms) -> Day? {
        let known = BillTerm(
            guid: terms.id, name: "", type: terms.isDays ? .days : .proximo, dueDays: terms.dueDays, cutoffDay: terms.isDays ? nil : terms.cutoffDay)
        return (try? billTermDueDate(postingDate: day.rawValue, term: known)).flatMap(Day.init)
    }

    static func shown(_ discount: LineDiscount) -> DiscountText {
        let order: DiscountText.Order = switch discount.order {
        case .beforeTax: .beforeTax
        case .together: .together
        case .afterTax: .afterTax
        }
        return .init(amount: plain(discount.amount) ?? "?", isPercent: discount.isPercent, order: order)
    }

    static func discount(_ text: DiscountText?) throws -> LineDiscount? {
        guard let text, let amount = InvoiceNumber.money(text.amount) else {
            if text == nil { return nil }
            throw invalid(say("The discount is not a number."))
        }
        guard amount.num != 0 else { return nil }
        let order: LineDiscount.Order = switch text.order {
        case .beforeTax: .beforeTax
        case .together: .together
        case .afterTax: .afterTax
        }
        return .init(amount: amount, isPercent: text.isPercent, order: order)
    }

    private static func shown(
        _ found: BusinessDocument, among documents: [BusinessDocument], partner: String, _ accounts: [Guid: String], isCash: Bool,
        worth: (Money) throws -> Money?
    ) throws -> ListBusiness.Document? {
        guard let opened = Day(found.opened) else { return nil }
        // One that was paid in parts is still one, whatever the accounts need.
        guard !documents.contains(where: { BookStore.isPart(found, of: $0) }) else { return nil }
        let parts = documents.filter { BookStore.isPart($0, of: found) }
        func turned(_ money: Money) -> Money { found.isCreditNote ? money.negated() : money }
        let total: Money? = if let left = found.total { try parts.compactMap(\.total).reduce(left, Money.add) } else { nil }
        let open = found.posted == nil && isCash ? found.toPay : found.open
        let nets = try found.worked?.nets ?? found.lines.map { try $0.amount(fraction: Money.coins(of: found.currency)) }
        let taxes = found.worked?.lineTaxes ?? found.lines.map { _ in Money.zero }
        let lines = try zip(zip(found.lines, nets), taxes).filter { !isPaid($0.0.0, by: parts) }.map { both, tax in
            let (line, net) = both
            return ListBusiness.Line(
                id: line.guid, date: Day(line.day) ?? opened, text: line.text, quantity: plain(turned(line.quantity)) ?? "?",
                price: plain(line.price) ?? "?", amount: try cents(turned(net)), accountId: line.account,
                discount: line.discount.map(shown), tax: line.tax.map { .init(id: $0.table, isIncluded: $0.isIncluded) }, isByCard: line.isByCard,
                isCharged: line.isCharged, isShared: line.other != nil, action: line.action, taxAmount: tax.num == 0 ? nil : try cents(turned(tax)))
        }
        // No money moved: a credit note was used for an invoice.
        func other(_ payment: Guid) -> String {
            guard let one = documents.first(where: { $0.isCreditNote != found.isCreditNote && $0.payments.contains { $0.id == payment } }) else { return "" }
            let number = documents.first { BookStore.isPart(one, of: $0) }?.number ?? one.number
            return one.isCreditNote ? say("Credit note \(number)") : one.kind.pick(say("Invoice \(number)"), say("Bill \(number)"), say("Expense voucher \(number)"))
        }
        let paid = (parts.flatMap(\.payments) + found.payments).sorted { $0.day < $1.day }
        let payments = try paid.compactMap { payment -> ListBusiness.Payment? in
            guard let day = Day(payment.day) else { return nil }
            return .init(id: payment.id, date: day, amount: try cents(turned(payment.amount)), account: payment.account.map { accounts[$0] ?? "" } ?? other(payment.id))
        }
        // Where nobody said when, a month is what the app offers for posting too.
        let waits = isCash && found.posted == nil && open.num > 0
        let due = try found.due ?? (waits ? addDays(found.opened, 30) : nil)
        let isPlain = found.worked != nil && found.lines.allSatisfy { line in
            plain(line.quantity) != nil && plain(line.price) != nil && line.discount.map { plain($0.amount) != nil } ?? true
        }
        let invoice = found.kind == .invoice ? nil : found.lines.lazy.compactMap(\.other).first
        let chargedOn = invoice.map { id in documents.first { $0.id == id }?.number ?? "" }
        return .init(
            id: found.id, number: found.number, partnerId: found.partner, partnerName: partner, opened: opened,
            posted: found.posted.flatMap(Day.init), due: due.flatMap(Day.init), reference: found.reference, notes: found.notes,
            isCreditNote: found.isCreditNote, total: try total.map { try cents(turned($0)) }, open: try cents(open), lines: lines,
            payments: payments, canEdit: found.posted == nil && isPlain && chargedOn == nil,
            taxes: try (found.worked?.taxes ?? []).filter { $0.amount.num != 0 }.map {
                .init(account: accounts[$0.account] ?? "", amount: try cents(turned($0.amount)))
            }, termsId: found.terms, jobId: found.job, card: found.card.num == 0 ? nil : try cents(found.card),
            chargeToId: found.chargeTo, chargedOn: chargedOn, currency: found.currency, worth: try worth(open).map(cents), link: found.link)
    }

    /// A line that only says that a part was paid.
    private static func isPaid(_ line: DocumentLine, by parts: [BusinessDocument]) -> Bool {
        line.price.num < 0 && parts.contains { $0.number == line.action }
    }

    func setCashBasis(_ isCash: Bool) async throws -> SetCashBasis.Reply {
        let store = try opened().store
        try await saving { try await store.setCashBasis(isCash) }
        return .init()
    }

    func saveDocument(_ call: SaveDocument) async throws -> BusinessDone {
        let store = try opened().store
        let fields = try await fields(call, in: store)
        try await checked {
            var fields = fields
            if case .new(let card, let number) = call.partner {
                // Trying again, or typing a name that is there already, adds no second one.
                let name = Self.short(card.name).lowercased()
                let known = try await store.partners(call.kind).first { $0.fields.name.lowercased() == name }?.id
                if let known {
                    fields.partner = known
                } else {
                    fields.partner = try await store.addPartner(call.kind, Self.fields(card), number: Self.short(number), currency: card.currency, ids: self.ids)
                }
            }
            try await store.saveDraft(call.kind, fields, as: call.id, ids: self.ids)
        }
        return .init(id: call.id)
    }

    private func fields(_ call: SaveDocument, in store: BookStore) async throws -> BookStore.DocumentFields {
        let old = try await store.documents()
        let known = old.first { $0.id == call.id }
        // One that was left empty keeps what it was given.
        let number = Self.short(call.number).isEmpty ? known?.number ?? "" : Self.short(call.number)
        guard number.isEmpty || !old.contains(where: { $0.kind == call.kind && $0.number == number && $0.id != call.id }) else {
            throw Self.invalid(call.kind.pick(
                say("There is another invoice with the number \(number)."), say("There is another bill with the number \(number)."),
                say("There is another expense voucher with the number \(number).")))
        }
        var partner = call.id, terms = known?.terms
        switch call.partner {
        case .known(let id):
            guard let found = try await store.partners(call.kind).first(where: { $0.id == id }) else { throw Self.gone(call.kind) }
            partner = id
            if known == nil { terms = found.terms }
        case .new(let card, _):
            guard !Self.short(card.name).isEmpty else { throw Self.nameless(call.kind) }
        }
        if let choice = call.terms { terms = choice.id }
        let isCredit = known?.isCreditNote ?? call.isCreditNote
        let lines = try call.lines.map { line in
            guard let quantity = InvoiceNumber.money(line.quantity), let price = InvoiceNumber.money(line.price) else {
                throw Self.invalid(say("\"\(line.text)\" needs a quantity and a price."))
            }
            let before = known?.lines.first { $0.guid != nil && $0.guid == line.id }
            return DocumentLine(
                guid: line.id, day: line.date.rawValue, text: Self.short(line.text), action: before?.action ?? Self.short(line.action),
                quantity: isCredit ? quantity.negated() : quantity, price: price, account: line.accountId,
                discount: call.kind == .invoice ? try Self.discount(line.discount) : nil,
                tax: line.tax.map { LineTax(table: $0.id, isIncluded: $0.isIncluded) }, isByCard: call.kind == .voucher && line.isByCard, isCharged: call.kind != .invoice && line.isCharged)
        }
        // What was paid already stays paid.
        let parts = known.map { known in old.filter { BookStore.isPart($0, of: known) } } ?? []
        guard parts.isEmpty || partner == known?.partner else { throw Self.invalid(call.kind.pick(
            say("A part of it is paid, so it stays with this customer."), say("A part of it is paid, so it stays with this vendor."),
            say("A part of it is paid, so it stays with this employee."))) }
        let paid = known?.lines.filter { Self.isPaid($0, by: parts) } ?? []
        if !paid.isEmpty, try await store.worth(lines + paid).num * (isCredit ? -1 : 1) <= 0 {
            throw Self.invalid(say("The total must be more than what was paid already."))
        }
        return .init(
            partner: partner, number: number, opened: call.opened.rawValue, reference: Self.short(call.reference),
            notes: Self.short(call.notes), terms: terms, due: call.due?.rawValue ?? known.flatMap { $0.posted == nil ? $0.due : nil },
            lines: lines + paid, isCreditNote: isCredit, job: call.job.map(\.id), chargeTo: call.chargeTo.map(\.id))
    }

    func linkDocument(_ call: LinkDocument) async throws -> BusinessDone {
        let store = try opened().store, link = try Self.webLink(call.link)
        try await checked { try await store.link(link ?? "", toDocument: call.id) }
        return .init(id: call.id)
    }

    func moveDocument(_ call: MoveDocument) async throws -> BusinessDone {
        let store = try opened().store
        switch call.step {
        case .post(let day, let due):
            let found = try await find(call.id, in: store)
            try await checked {
                let usual = call.accountId == nil ? try await self.holder(found.kind, found.currency, in: store) : nil
                guard let account = call.accountId ?? usual else { return }
                try await store.post(
                    document: call.id, on: day.rawValue, due: due.rawValue, account: account, memo: Self.short(call.memo ?? ""),
                    isSeparate: call.isSeparate ?? false, ids: self.ids)
            }
        case .unpost: try await checked { try await store.unpost(document: call.id) }
        case .delete:
            let all = try await store.documents()
            try await checked {
                if let found = all.first(where: { $0.id == call.id }), all.contains(where: { BookStore.isPart($0, of: found) }) {
                    throw BusinessError.hasPayments
                }
                try await store.deleteDraft(call.id)
            }
        }
        return .init(id: call.id)
    }

    func pay(_ call: PayDocument) async throws -> BusinessDone {
        let store = try opened().store
        let found = try await find(call.id, in: store), amount = try Money.parse(call.amount.rawValue, in: found.currency)
        let own = try await currency(of: store), units = try await store.foreignAccounts(), unit = units[call.accountId]?.code ?? own
        let done = try await settle(
            [found], .init(
                id: call.paymentId, amount: amount, day: call.date.rawValue, account: call.accountId, number: Self.short(call.number),
                memo: Self.short(call.memo), existing: call.existing, keepsRest: call.keepsRest,
                paid: try call.paid.map { try Money.parse($0.rawValue, in: unit) }), in: store)
        return .init(id: done)
    }

    /// With several, each gets what is open, in this order.
    func settle(_ found: [BusinessDocument], _ payment: PaymentDetails, in store: BookStore) async throws -> Guid {
        guard let first = found.first else { throw Self.invalid(say("Choose an invoice or a bill.")) }
        if try await store.transactions().contains(where: { $0.guid == payment.id }) { return payment.id }
        if found.contains(where: { $0.posted == nil }), try await store.isCashBasis() != true { throw Self.invalid(say("It is a draft. Post it first.")) }
        var done = payment.id
        try await checked {
            let account = if let known = found.compactMap(\.account).first { known } else { try await self.holder(first.kind, first.currency, in: store) }
            done = try await store.settle(documents: found.map(\.id), payment, holder: account, ids: self.ids)
        }
        return done
    }

    func takeBack(_ id: Guid) async throws -> BusinessDone {
        let (book, store) = try opened()
        var result = BookStore.TakenBack.kept
        try await checked { result = try await store.takeBack(payment: id, ids: self.ids) }
        // What the bank sent is still true, so it waits for another decision.
        if result == .deleted {
            try change(book) { record in
                for index in record.rows.indices where record.rows[index].transaction == id {
                    record.rows[index].status = .pending
                    record.rows[index].transaction = nil
                }
            }
        }
        return .init(id: id)
    }

    // MARK: What may have paid what

    /// An invoice or bill that waits for money.
    struct Waiting {
        let id: Guid
        let kind: BusinessKind
        let number: String
        let partner: String
        let opened: Day
        let open: Money
        let currency: String
    }

    func waiting(in store: BookStore) async throws -> [Waiting] {
        let documents = try await store.documents()
        guard !documents.isEmpty else { return [] }
        let isCash = try await store.isCashBasis() == true
        var names: [Guid: String] = [:]
        for kind in BusinessKind.allCases {
            for partner in try await store.partners(kind) { names[partner.id] = partner.fields.name }
        }
        return documents.compactMap { found in
            guard !found.isCreditNote, let opened = Day(found.opened) else { return nil }
            let open = found.posted != nil || isCash ? found.toPay : .zero
            guard open.num > 0 else { return nil }
            return .init(
                id: found.id, kind: found.kind, number: found.number, partner: names[found.partner] ?? "", opened: opened,
                open: open.normalized(), currency: found.currency)
        }
    }

    /// The one that this can only be: of the same amount, and named by the bank when
    /// there are several. Of several for one customer, the oldest.
    static func payment(_ value: Money, on day: Day, _ payee: String, _ waiting: [Waiting]) -> PendingBankTransaction.Payment? {
        let waiting = waiting.filter { ($0.kind == .invoice) == (value.num > 0) }
        let amount = (value.num < 0 ? value.negated() : value).normalized()
        // Some pay a few days before the invoice is written.
        let same = waiting.filter { $0.open == amount && ($0.opened <= day || $0.opened.days(to: day) <= 7) }
        let named = same.filter { isNamed($0.partner, in: payee) }
        if same.isEmpty { return several(amount, on: day, payee, waiting) }
        let left = named.isEmpty ? same : named
        guard let first = left.min(by: { ($0.opened, $0.number) < ($1.opened, $1.number) }),
              left.allSatisfy({ $0.partner == first.partner && $0.kind == first.kind }) else { return nil }
        return .init(documentIds: [first.id], kind: first.kind, numbers: [first.number], partner: first.partner)
    }

    /// Those of one customer, whom the bank names, that come to this amount in only one way.
    private static func several(_ amount: Money, on day: Day, _ payee: String, _ waiting: [Waiting]) -> PendingBankTransaction.Payment? {
        let named = waiting.filter { isNamed($0.partner, in: payee) && ($0.opened <= day || $0.opened.days(to: day) <= 7) }
            .sorted { ($0.opened, $0.number) < ($1.opened, $1.number) }
        // Beyond a dozen, some of them come to almost any amount.
        guard let first = named.first, (2...12).contains(named.count), named.allSatisfy({ $0.partner == first.partner && $0.kind == first.kind }) else { return nil }
        func cents(_ money: Money) -> Int64? { money.denom > 0 && 1_000 % money.denom == 0 ? money.num * (1_000 / money.denom) : nil }
        let opens = named.compactMap { cents($0.open) }
        guard let wanted = cents(amount), opens.count == named.count else { return nil }
        let ways = (1..<(1 << named.count)).filter { way in
            named.indices.reduce(0) { way & (1 << $1) == 0 ? $0 : $0 + opens[$1] } == wanted
        }
        guard ways.count == 1 else { return nil }
        let chosen = named.indices.filter { ways[0] & (1 << $0) != 0 }.map { named[$0] }
        return .init(documentIds: chosen.map(\.id), kind: first.kind, numbers: chosen.map(\.number), partner: first.partner)
    }

    /// Banks shorten names and turn them round, so one longer word is enough.
    static func isNamed(_ partner: String, in text: String) -> Bool {
        func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count >= 4 }.map(String.init)) }
        return !words(partner).isDisjoint(with: words(text))
    }

    func possiblePayments(_ id: Guid) async throws -> ListPossiblePayments.Reply {
        let store = try opened().store
        let found = try await find(id, in: store)
        let open = found.toPay.normalized()
        let name = try await store.partners(found.kind).first { $0.id == found.partner }?.fields.name ?? ""
        let all = try await store.possiblePayments(for: id).map { (item: $0, isSame: $0.amount.normalized() == open, isNamed: Self.isNamed(name, in: $0.description)) }
        return .init(items: try all.filter { $0.isSame || $0.isNamed }
            .sorted { ($0.isNamed ? 1 : 0, $0.isSame ? 1 : 0, $0.item.day) > ($1.isNamed ? 1 : 0, $1.isSame ? 1 : 0, $1.item.day) }
            .prefix(10).compactMap { one in
                guard let day = Day(one.item.day) else { return nil }
                return .init(
                    id: one.item.transaction, date: day, description: one.item.description, amount: try Self.cents(one.item.amount),
                    accountId: one.item.account)
            })
    }

    func saveTerms(_ call: SaveTerms) async throws -> BusinessDone {
        let store = try opened().store
        do {
            guard let new = call.terms else {
                try await store.deleteBillTerm(call.id)
                return .init(id: call.id)
            }
            let name = Self.short(new.name)
            guard !name.isEmpty else { throw Self.invalid(say("Enter a name.")) }
            guard try await !store.billTerms().contains(where: { !$0.invisible && $0.guid != call.id && $0.name.lowercased() == name.lowercased() }) else {
                throw Self.invalid(say("There are payment terms with this name already."))
            }
            guard let discount = InvoiceNumber.money(new.discount.isEmpty ? "0" : new.discount) else { throw Self.invalid(say("The discount is not a number.")) }
            guard new.isDays ? (0...3650).contains(new.dueDays) : (1...31).contains(new.dueDays) else { throw Self.invalid(say("Enter how many days.")) }
            let known = try await store.billTerm(call.id)
            let draft = BillTermDraft(
                name: name, description: known?.description ?? "", type: new.isDays ? .days : .proximo, dueDays: new.dueDays,
                discountDays: new.discountDays, discount: discount, cutoffDay: new.isDays ? nil : new.cutoffDay)
            try await saving { try await store.saveBillTerm(call.id, draft) }
        } catch BillTermEditError.billTermInUse {
            throw Self.invalid(say("There are invoices, bills, customers or vendors with these terms, so they cannot be deleted."))
        } catch BillTermEditError.unknownBillTerm {
            throw ToolFailure(code: .notFound, message: say("It is no longer in your book."), retryable: false)
        }
        return .init(id: call.id)
    }

    func useCredit(_ call: UseCredit) async throws -> BusinessDone {
        let store = try opened().store
        let found = try await find(call.creditId, in: store)
        _ = try await find(call.documentId, in: store)
        try await checked {
            let account = try await self.holder(found.kind, found.currency, in: store)
            try await store.use(credit: call.creditId, for: call.documentId, on: call.date.rawValue, as: call.useId, holder: account, ids: self.ids)
        }
        return .init(id: call.useId)
    }

    func useAhead(_ call: UseAhead) async throws -> BusinessDone {
        let store = try opened().store
        let found = try await find(call.documentId, in: store)
        if found.posted == nil, try await store.isCashBasis() != true { throw Self.invalid(say("It is a draft. Post it first.")) }
        try await checked { try await store.useAhead(for: call.documentId, on: call.date.rawValue, ids: self.ids) }
        return .init(id: call.documentId)
    }

    func saveTaxRate(_ call: SaveTaxRate) async throws -> BusinessDone {
        let store = try opened().store
        let name = Self.short(call.title)
        guard let parts = call.parts else {
            try await checked { try await store.deleteTaxTable(call.id) }
            return .init(id: call.id)
        }
        // GnuCash finds them by their names.
        guard try await !store.taxTables().contains(where: { !$0.invisible && $0.guid != call.id && $0.name.lowercased() == name.lowercased() }) else {
            throw Self.invalid(say("There is a sales tax with this name already."))
        }
        let amounts = try parts.map { part in
            guard let amount = InvoiceNumber.money(part.amount) else { throw Self.invalid(say("The rate is not a number.")) }
            return amount
        }
        try await checked {
            guard !name.isEmpty else { throw BusinessError.nameMissing }
            guard !amounts.isEmpty else { throw BusinessError.taxMissing }
            var entries: [TaxTableEntry] = []
            for (part, amount) in zip(parts, amounts) {
                let account = if let known = part.accountId { known } else { try await self.taxHolder(in: store) }
                entries.append(.init(accountGuid: account, type: part.isPercent ? .percent : .value, amount: amount))
            }
            try await store.saveTaxTable(call.id, name: name, entries)
        }
        return .init(id: call.id)
    }

    func savePartner(_ call: SavePartner) async throws -> BusinessDone {
        let store = try opened().store
        var known: Partner?
        for kind in BusinessKind.allCases where known == nil { known = try await store.partners(kind).first { $0.id == call.id } }
        guard let known else { throw Self.gone(.invoice) }
        let hasDocuments = try await store.documents().contains { $0.partner == call.id }
        try await checked {
            guard let card = call.card else { return try await store.deletePartner(call.id) }
            // Their sums would be of two currencies.
            if let currency = card.currency, currency != known.currency, hasDocuments { throw BusinessError.otherCurrency }
            var fields = Self.fields(card)
            fields.isActive = known.fields.isActive
            try await store.changePartner(call.id, fields, terms: call.terms.map(\.id), currency: card.currency)
        }
        return .init(id: call.id)
    }

    func importDocuments(_ call: ImportDocuments) async throws -> ImportDocuments.Reply {
        let store = try opened().store
        var new: [BookStore.NewDocument] = []
        let drafts = Set(try await store.documents().filter { $0.posted == nil }.map(\.id))
        for item in call.items {
            let fields = try await fields(item.document, in: store)
            let owner: BookStore.NewDocument.Owner = switch item.document.partner {
            case .known(let id): .known(id)
            case .new(let card, let number): .new(Self.fields(card), number: Self.short(number))
            }
            new.append(.init(
                owner: owner, fields: fields, replaces: drafts.contains(item.document.id) ? item.document.id : nil,
                posting: item.posting.map { ($0.on.rawValue, $0.due.rawValue) }))
        }
        let all = new
        try await checked {
            var accounts: [String: Guid] = [:]
            let own = try await self.currency(of: store), partners = try await store.partners(call.kind)
            for new in all where new.posting != nil {
                let code: String = if case .known(let id) = new.owner { partners.first { $0.id == id }?.currency ?? own } else { own }
                if accounts[code] == nil { accounts[code] = try await self.holder(call.kind, code, in: store) }
            }
            try await store.add(all, call.kind, accounts: accounts, ids: self.ids)
        }
        return .init(count: all.count)
    }

    // MARK: Helpers

    /// "Accounts Receivable" or "Accounts Payable": the one used last, any other, or a new one.
    func holder(_ kind: BusinessKind, _ currency: String, in store: BookStore) async throws -> Guid {
        let foreign = try await store.foreignAccounts(), own = try await self.currency(of: store)
        let all = Self.flat(try await store.accounts()).map(\.account)
        let usable = Set(all.filter { $0.accountType == kind.accountType && !$0.placeholder && (foreign[$0.guid]?.code ?? own) == currency }.map(\.guid))
        let used = try await store.documents().filter { $0.kind == kind && $0.posted != nil && $0.currency == currency }.max { ($0.posted ?? "") < ($1.posted ?? "") }
        if let account = used?.account, usable.contains(account) { return account }
        if let account = all.first(where: { usable.contains($0.guid) }) { return account.guid }
        let top = all.first { $0.accountType == (kind == .invoice ? "ASSET" : "LIABILITY") }
        let name = kind == .invoice ? say("Accounts Receivable") : say("Accounts Payable")
        let draft = AccountDraft(name: currency == own ? name : "\(name) \(currency)", type: kind == .invoice ? .receivable : .payable, parentGuid: top?.guid)
        // What is owed is in the currency of the invoice, as in GnuCash.
        guard currency != own else { return try await store.createAccount(draft, ids: ids) }
        return try await store.saveAccount(nil, as: draft, unit: currency, notes: "", ids: ids)
    }

    /// Where sales tax waits until it is paid: the account of another tax, one with that name, or a new one.
    private func taxHolder(in store: BookStore) async throws -> Guid {
        let foreign = try await store.foreignAccounts(), name = say("Sales tax")
        let all = Self.flat(try await store.accounts()).map(\.account).filter { !$0.placeholder && foreign[$0.guid] == nil }
        let used = Set(try await store.taxTables().flatMap(\.entries).map(\.accountGuid))
        if let known = all.first(where: { used.contains($0.guid) && $0.accountType == "LIABILITY" }) { return known.guid }
        if let known = all.first(where: { $0.accountType == "LIABILITY" && $0.name.lowercased() == name.lowercased() }) { return known.guid }
        let top = Self.flat(try await store.accounts()).map(\.account).first { $0.accountType == "LIABILITY" }
        return try await store.createAccount(.init(name: name, type: .liability, parentGuid: top?.guid), ids: ids)
    }

    func find(_ id: Guid, in store: BookStore) async throws -> BusinessDocument {
        guard let found = try await store.documents().first(where: { $0.id == id }) else {
            throw ToolFailure(code: .notFound, message: say("It is no longer in your book."), retryable: false)
        }
        return found
    }

    static func noPrice(of unit: String, in other: String) -> ToolFailure {
        invalid(say("Your book has no price that says what \(unit) is worth in \(other). Add one under Settings, Prices."))
    }

    /// Says what the book refuses, in words.
    private func checked(_ work: () async throws -> Void) async throws {
        let refusal: BusinessError? = try await saving {
            do {
                try await work()
                return nil
            } catch let error as BusinessError {
                return error
            }
        }
        guard let refusal else { return }
        throw switch refusal {
        case .unknownDocument, .unknownPartner:
            ToolFailure(code: .notFound, message: say("It is no longer in your book."), retryable: false)
        case .nameMissing: Self.invalid(say("Enter a name."))
        case .partnerInUse: Self.invalid(say("There are invoices, bills or jobs with this name, so it cannot be deleted."))
        case .posted: Self.invalid(say("It is posted. Take that back first."))
        case .notPosted: Self.invalid(say("It is a draft. Post it first."))
        case .noLines: Self.invalid(say("Add a line first."))
        case .lineWithoutAccount: Self.invalid(say("Every line needs a category."))
        case .unknownTax: Self.invalid(say("Its sales tax is no longer in your book. Choose another."))
        case .taxInUse: Self.invalid(say("There are invoices or bills with this sales tax, so it cannot be deleted."))
        case .unknownTerms: Self.invalid(say("Its payment terms are no longer in your book. Choose others."))
        case .unknownJob: Self.invalid(say("This job is no longer in your book. Choose another."))
        case .jobInUse: Self.invalid(say("There are invoices or bills for this job, so it cannot be deleted or given to somebody else."))
        case .taxMissing: Self.invalid(say("Enter a rate."))
        case .otherCurrency: Self.invalid(say("Those are in different currencies."))
        case .noPrice(let unit, let other):
            Self.noPrice(of: unit, in: other)
        case .hasPayments: Self.invalid(say("It has payments. Take those back first."))
        case .tooMuch: Self.invalid(say("That is more than what is open."))
        case .paidLater: Self.invalid(say("More was paid after this. Take the last payment back first."))
        case .nothingToPay: Self.invalid(say("There is nothing left to pay."))
        case .wrongAccount: Self.invalid(say("Choose a bank account, a card or cash."))
        case .partlyByCard: Self.invalid(say("A part of it was paid by card, so pay back all of the rest at once."))
        case .onInvoice: Self.invalid(say("A line of it is on an invoice. Take it off there first."))
        case .reconciled: Self.invalid(say("Its card statement is reconciled, so it stays as it is."))
        }
    }

    private static func gone(_ kind: BusinessKind) -> ToolFailure {
        ToolFailure(
            code: .notFound, message: kind.pick(
                say("That customer is no longer in your book."), say("That vendor is no longer in your book."), say("That employee is no longer in your book.")),
            retryable: false)
    }

    private static func nameless(_ kind: BusinessKind) -> ToolFailure {
        invalid(kind.pick(say("Choose a customer."), say("Choose a vendor."), say("Choose an employee.")))
    }

    static func short(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000)) }

    private static func fields(_ card: PartnerCard) -> PartnerFields {
        PartnerFields(
            name: short(card.name), contact: short(card.contact), address: card.address.prefix(4).map(short), phone: short(card.phone),
            email: short(card.email), notes: short(card.notes), card: card.cardAccountId, extras: card.extras.map(extras),
            rate: card.rate.map { InvoiceNumber.money($0)?.normalized() ?? .zero }, hours: card.hours.map { InvoiceNumber.money($0)?.normalized() ?? .zero })
    }

    private static func extras(_ card: PartnerExtrasCard) -> PartnerExtras {
        var extras = PartnerExtras()
        (extras.fax, extras.shipName, extras.shipAddress) = (short(card.fax), short(card.shipName), card.shipAddress.prefix(4).map(short))
        while extras.shipAddress.last?.isEmpty == true { extras.shipAddress.removeLast() }
        extras.discount = InvoiceNumber.money(card.discount)?.normalized() ?? .zero
        extras.credit = InvoiceNumber.money(card.creditLimit)?.normalized() ?? .zero
        (extras.tax, extras.includesTax, extras.isUntaxed) = (card.taxId, card.includesTax, card.taxId == nil && card.isUntaxed)
        return extras
    }

    private static func card(_ extras: PartnerExtras) -> PartnerExtrasCard {
        func text(_ money: Money) -> String { money.num == 0 ? "" : plain(money) ?? "" }
        return PartnerExtrasCard(
            fax: extras.fax, shipName: extras.shipName, shipAddress: extras.shipAddress, discount: text(extras.discount), creditLimit: text(extras.credit), taxId: extras.tax,
            includesTax: extras.includesTax, isUntaxed: extras.isUntaxed)
    }

    private static func card(_ fields: PartnerFields, _ currency: String) -> PartnerCard {
        var address = fields.address
        while address.last?.isEmpty == true { address.removeLast() }
        return PartnerCard(
            name: fields.name, contact: fields.contact, address: address, phone: fields.phone, email: fields.email, notes: fields.notes,
            cardAccountId: fields.card, currency: currency, extras: fields.extras.map(card),
            rate: fields.rate.map { $0.num == 0 ? "" : plain($0) ?? "" }, hours: fields.hours.map { $0.num == 0 ? "" : plain($0) ?? "" })
    }

    /// "1.5". Nil for a third, say, which no decimal can write.
    static func plain(_ money: Money) -> String? {
        let value = money.normalized()
        for fraction in [Int64(1), 10, 100, 1_000, 10_000, 100_000, 1_000_000] where fraction % value.denom == 0 {
            return try? value.formatted(fraction: fraction)
        }
        return nil
    }
}

/// How quantities and prices are typed: "1.5", "1,234.50".
enum InvoiceNumber {
    static func money(_ text: String) -> Money? { InvoiceFile.number(text) }
}
