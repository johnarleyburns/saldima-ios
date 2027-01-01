// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// A customer, a vendor, an employee or a job. One that was only just made is nobody, until something is put in.
final class SchemeOwner: SchemeThing {
    enum Who {
        case partner(Partner)
        case job(Job, Partner?)
    }

    var who: Who?
    init(_ who: Who?) { self.who = who }

    override var name: String { "Owner \(title)" }
    override func isSame(_ other: SchemeThing) -> Bool { self === other || (other as? SchemeOwner).map { !guid.isEmpty && $0.guid == guid } ?? false }
    override var hash: Int { guid.hashValue }

    var partner: Partner? {
        switch who {
        case .partner(let partner): partner
        case .job(_, let partner): partner
        case nil: nil
        }
    }

    var job: Job? { if case .job(let job, _) = who { job } else { nil } }
    var guid: String { (job?.id ?? partner?.id)?.description ?? "" }
    var title: String { job?.name ?? partner?.fields.name ?? "" }
    var number: String { job?.number ?? partner?.number ?? "" }
    var isActive: Bool { job?.isActive ?? partner?.fields.isActive ?? false }
    /// 2 is a customer, 3 a job, 4 a vendor and 5 an employee.
    var type: Int { job != nil ? 3 : partner.map { $0.kind.pick(2, 4, 5) } ?? 0 }
}

final class SchemeInvoice: SchemeThing {
    let row: BusinessDocument
    let owner: SchemeOwner
    fileprivate(set) var lines: [SchemeLine] = []

    init(_ row: BusinessDocument, _ owner: SchemeOwner) { (self.row, self.owner) = (row, owner) }
    override var name: String { "Invoice \(row.number)" }

    /// 1 to 3, and 4 to 6 for credit notes.
    var type: Int { row.kind.pick(1, 2, 3) + (row.isCreditNote ? 3 : 0) }
    /// On paper a credit note has no minus.
    func shown(_ money: Money) -> SchemeValue { SchemeLibrary.value(row.isCreditNote ? money.negated() : money) }
    var taxes: [WorkedLines.Share] { row.worked?.taxes ?? [] }
    var tax: Money { taxes.reduce(.zero) { (try? Money.add($0, $1.amount)) ?? $0 } }
    var total: Money { row.worked?.total ?? .zero }
}

/// A line of an invoice or bill.
final class SchemeLine: SchemeThing {
    let row: DocumentLine
    unowned let invoice: SchemeInvoice
    let place: Int

    init(_ row: DocumentLine, _ invoice: SchemeInvoice, _ place: Int) { (self.row, self.invoice, self.place) = (row, invoice, place) }
    override var name: String { "Entry \(row.text)" }

    /// Whether it is asked as what it is: a line for a customer, or one of a vendor.
    func fits(_ isForCustomer: Bool) -> Bool { (invoice.row.kind == .invoice) == isForCustomer }
}

final class SchemeTaxTable: SchemeThing {
    let row: TaxTable
    init(_ row: TaxTable) { self.row = row }
    override var name: String { "TaxTable \(row.name)" }
}

final class SchemeTaxRate: SchemeThing {
    let row: TaxTableEntry
    init(_ row: TaxTableEntry) { self.row = row }
    override var name: String { "TaxTableEntry" }
}

final class SchemeTerm: SchemeThing {
    let row: BillTerm
    init(_ row: BillTerm) { self.row = row }
    override var name: String { "BillTerm \(row.name)" }
}

final class SchemeAddress: SchemeThing {
    let partner: Partner?
    init(_ partner: Partner?) { self.partner = partner }
    override var name: String { "Address" }
}

final class SchemeLot: SchemeThing {
    let row: SchemeBook.Lot
    let account: SchemeAccount
    fileprivate(set) var splits: [SchemeSplit] = []
    fileprivate(set) var invoice: SchemeInvoice?

    init(_ row: SchemeBook.Lot, _ account: SchemeAccount) { (self.row, self.account) = (row, account) }
    override var name: String { "Lot \(row.title)" }
    var balance: Money { splits.reduce(.zero) { (try? Money.add($0, $1.amount)) ?? $0 } }
}

final class SchemeBudget: SchemeThing {
    let row: SchemeBook.Budget
    init(_ row: SchemeBook.Budget) { self.row = row }
    override var name: String { "Budget \(row.name)" }
}

final class SchemeTrade {
    let owners: [SchemeOwner]
    let invoices: [SchemeInvoice]
    let tables: [SchemeTaxTable]
    let terms: [SchemeTerm]
    let budgets: [SchemeBudget]
    let lots: [SchemeLot]
    /// Of each split, by its guid.
    let lotOf: [Guid: SchemeLot]
    /// Whose entry it is, and which invoice it was made for.
    let ownerOf: [Guid: SchemeOwner]
    let invoiceOf: [Guid: SchemeInvoice]

    init(_ desk: SchemeDesk) {
        let trade = desk.book.trade
        let partners = Dictionary(trade.partners.map { ($0.id, $0) }) { first, _ in first }
        let made = Dictionary(trade.partners.map { ($0.id, SchemeOwner(.partner($0))) }) { first, _ in first }
        let jobs = Dictionary(trade.jobs.map { ($0.id, SchemeOwner(.job($0, partners[$0.partner]))) }) { first, _ in first }
        owners = trade.partners.compactMap { made[$0.id] } + trade.jobs.compactMap { jobs[$0.id] }
        invoices = trade.documents.map { row in
            let invoice = SchemeInvoice(row, row.job.flatMap { jobs[$0] } ?? made[row.partner] ?? SchemeOwner(nil))
            invoice.lines = row.lines.enumerated().map { SchemeLine($0.element, invoice, $0.offset) }
            return invoice
        }
        (tables, terms, budgets) = (trade.taxes.map(SchemeTaxTable.init), trade.terms.map(SchemeTerm.init), desk.book.budgets.map(SchemeBudget.init))
        var ownerOf: [Guid: SchemeOwner] = [:], invoiceOf: [Guid: SchemeInvoice] = [:]
        for invoice in invoices {
            for payment in invoice.row.payments where ownerOf[payment.id] == nil { ownerOf[payment.id] = invoice.owner }
            if let id = invoice.row.transaction { (invoiceOf[id], ownerOf[id]) = (invoice, invoice.owner) }
        }
        (self.ownerOf, self.invoiceOf) = (ownerOf, invoiceOf)

        lots = desk.book.lots.compactMap { row in desk.accounts[row.account].map { SchemeLot(row, $0) } }
        let byGuid = Dictionary(lots.map { ($0.row.guid, $0) }) { first, _ in first }
        var lotOf: [Guid: SchemeLot] = [:]
        for entry in lots.isEmpty ? [] : desk.entries where !entry.row.lots.isEmpty {
            let known = entry.rest.lots
            for split in entry.splits {
                guard let guid = split.row.guid, let lot = known[guid].flatMap({ byGuid[$0] }) else { continue }
                lotOf[guid] = lot
                lot.splits.append(split)
                if let invoice = invoiceOf[entry.row.guid], invoice.row.account == split.account.row.guid { lot.invoice = invoice }
            }
        }
        self.lotOf = lotOf
    }
}

extension SchemeLibrary {
    private static func day(_ text: String?) -> SchemeValue { .int(text.flatMap(SchemeDates.time).map(SchemeDates.neutral) ?? -1) }

    func trade() {
        let desk = desk
        for (name, number) in [
            ("UNDEFINED", 0), ("CUST-INVOICE", 1), ("VEND-INVOICE", 2), ("EMPL-INVOICE", 3), ("CUST-CREDIT-NOTE", 4), ("VEND-CREDIT-NOTE", 5), ("EMPL-CREDIT-NOTE", 6),
        ] { machine.define("GNC-INVOICE-" + name, .int(number)) }
        for (name, number) in [("CUSTOMER", 2), ("JOB", 3), ("VENDOR", 4), ("EMPLOYEE", 5)] { machine.define("GNC-OWNER-" + name, .int(number)) }
        machine.define("GNC-AMT-TYPE-VALUE", .int(1))
        machine.define("GNC-AMT-TYPE-PERCENT", .int(2))

        // There is no way to list all of them in GnuCash but this one.
        machine.define("qof-query-create-for-invoices", 0, 0) { _, _ in .thing(SchemeQuery()) }
        machine.define("qof-query-run-for-invoices", 1, 1) { _, _ in .list(desk.trade.invoices.map(SchemeValue.thing)) }

        invoices()
        lines()
        owners()

        ask("gncTaxTableGetName", SchemeTaxTable.self) { .text($0.row.name) }
        ask("gncTaxTableReturnGUID", SchemeTaxTable.self) { .text($0.row.guid.description) }
        ask("gncTaxTableGetEntries", SchemeTaxTable.self) { .list($0.row.entries.map { .thing(SchemeTaxRate($0)) }) }
        ask("gncTaxTableEntryGetAccount", SchemeTaxRate.self) { Self.maybe(desk.accounts[$0.row.accountGuid]) }
        ask("gncTaxTableEntryGetType", SchemeTaxRate.self) { .int($0.row.type == .percent ? 2 : 1) }
        ask("gncTaxTableEntryGetAmount", SchemeTaxRate.self) { Self.value($0.row.amount) }
        ask("gncBillTermGetName", SchemeTerm.self, or: .text("")) { .text($0.row.name) }
        ask("gncBillTermGetDescription", SchemeTerm.self, or: .text("")) { .text($0.row.description) }
        ask("gncBillTermGetDueDays", SchemeTerm.self) { .int($0.row.dueDays) }
        ask("gncBillTermGetDiscountDays", SchemeTerm.self) { .int($0.row.discountDays) }
        ask("gncBillTermGetDiscount", SchemeTerm.self) { Self.value($0.row.discount) }
        ask("gncBillTermGetCutoff", SchemeTerm.self) { .int($0.row.cutoffDay ?? 0) }
        ask("gncBillTermGetType", SchemeTerm.self) { .int($0.row.type == .days ? 1 : 2) }

        ask("xaccSplitGetLot", SchemeSplit.self) { Self.maybe($0.row.guid.flatMap { desk.trade.lotOf[$0] }) }
        // The last one of the file first.
        ask("xaccAccountGetLotList", SchemeAccount.self, or: .null) { account in .list(desk.trade.lots.reversed().filter { $0.account === account }.map(SchemeValue.thing)) }
        ask("gnc-lot-get-title", SchemeLot.self) { .text($0.row.title) }
        ask("gnc-lot-get-notes", SchemeLot.self) { .text($0.row.notes) }
        ask("gncLotReturnGUID", SchemeLot.self) { .text($0.row.guid.description) }
        ask("gnc-lot-get-balance", SchemeLot.self) { Self.value($0.balance) }
        ask("gnc-lot-is-closed", SchemeLot.self) { .bool($0.balance.num == 0) }
        ask("gnc-lot-count-splits", SchemeLot.self) { .int($0.splits.count) }
        ask("gnc-lot-get-split-list", SchemeLot.self) { .list($0.splits.map(SchemeValue.thing)) }
        ask("gnc-lot-get-earliest-split", SchemeLot.self) { Self.maybe($0.splits.first) }
        ask("gnc-lot-get-latest-split", SchemeLot.self) { Self.maybe($0.splits.last) }
        ask("gnc-lot-get-account", SchemeLot.self) { .thing($0.account) }
    }

    private func invoices() {
        let desk = desk
        typealias Invoice = SchemeInvoice
        ask("gncInvoiceGetID", Invoice.self, or: .text("")) { .text($0.row.number) }
        ask("gncInvoiceReturnGUID", Invoice.self) { .text($0.row.id.description) }
        ask("gncInvoiceGetType", Invoice.self) { .int($0.type) }
        ask("gncInvoiceGetTypeString", Invoice.self) { .text($0.row.isCreditNote ? "Credit Note" : $0.row.kind.pick("Invoice", "Bill", "Expense")) }
        ask("gncInvoiceGetIsCreditNote", Invoice.self) { .bool($0.row.isCreditNote) }
        ask("gncInvoiceGetActive", Invoice.self) { _ in .bool(true) }
        ask("gncInvoiceIsPosted", Invoice.self, or: .bool(false)) { .bool($0.row.posted != nil) }
        ask("gncInvoiceIsPaid", Invoice.self, or: .bool(false)) { .bool($0.row.posted != nil && $0.row.open.num == 0) }
        ask("gncInvoiceGetDateOpened", Invoice.self) { Self.day($0.row.opened) }
        ask("gncInvoiceGetDatePosted", Invoice.self) { Self.day($0.row.posted) }
        ask("gncInvoiceGetDateDue", Invoice.self) { Self.day($0.row.posted == nil ? nil : $0.row.due ?? $0.row.posted) }
        ask("gncInvoiceGetBillingID", Invoice.self) { .text($0.row.reference) }
        ask("gncInvoiceGetNotes", Invoice.self) { .text($0.row.notes) }
        ask("gncInvoiceGetDocLink", Invoice.self) { .text($0.row.link) }
        ask("gncInvoiceGetOwner", Invoice.self) { .thing($0.owner) }
        ask("gncInvoiceGetBillTo", Invoice.self) { invoice in .thing(desk.trade.owners.first { $0.guid == invoice.row.chargeTo?.description } ?? SchemeOwner(nil)) }
        ask("gncInvoiceGetCurrency", Invoice.self) { .thing(desk.commodity(CommodityRef(space: "CURRENCY", id: $0.row.currency))) }
        ask("gncInvoiceGetTerms", Invoice.self) { invoice in Self.maybe(desk.trade.terms.first { $0.row.guid == invoice.row.terms }) }
        ask("gncInvoiceGetEntries", Invoice.self) { .list($0.lines.map(SchemeValue.thing)) }
        ask("gncInvoiceGetPostedTxn", Invoice.self) { invoice in Self.maybe(desk.entries.first { $0.row.guid == invoice.row.transaction }) }
        ask("gncInvoiceGetPostedAcc", Invoice.self) { Self.maybe($0.row.account.flatMap { desk.accounts[$0] }) }
        ask("gncInvoiceGetPostedLot", Invoice.self) { invoice in Self.maybe(desk.trade.lots.first { $0.invoice === invoice }) }
        ask("gncInvoiceGetTotal", Invoice.self) { $0.shown($0.total) }
        ask("gncInvoiceGetTotalTax", Invoice.self) { $0.shown($0.tax) }
        ask("gncInvoiceGetTotalSubtotal", Invoice.self) { $0.shown((try? Money.add($0.total, $0.tax.negated())) ?? .zero) }
        ask("gncInvoiceGetTotalTaxList", Invoice.self) { invoice in
            .list(invoice.taxes.compactMap { tax in desk.accounts[tax.account].map { .pair(SchemePair(.thing($0), invoice.shown(tax.amount))) } })
        }
        ask("gncInvoiceGetInvoiceFromTxn", SchemeEntry.self) { Self.maybe(desk.trade.invoiceOf[$0.row.guid]) }
        ask("gncInvoiceGetInvoiceFromLot", SchemeLot.self, or: .null) { Self.maybe($0.invoice) }
        machine.define("gncInvoiceLookup", 2, 2) { values, _ in
            let guid = values[1].displayed
            return Self.maybe(desk.trade.invoices.first { $0.row.id.description == guid })
        }
    }

    private func lines() {
        let desk = desk
        typealias Line = SchemeLine
        let none = SchemeValue.int(0)
        ask("gncEntryGetDate", Line.self) { Self.day($0.row.day) }
        ask("gncEntryGetDescription", Line.self) { .text($0.row.text) }
        ask("gncEntryGetAction", Line.self) { .text($0.row.action) }
        ask("gncEntryGetNotes", Line.self) { _ in .text("") }
        ask("gncEntryGetQuantity", Line.self) { Self.value($0.row.quantity) }
        ask("gncEntryGetInvPrice", Line.self) { $0.fits(true) ? Self.value($0.row.price) : none }
        ask("gncEntryGetBillPrice", Line.self) { $0.fits(false) ? Self.value($0.row.price) : none }
        ask("gncEntryGetInvAccount", Line.self) { $0.fits(true) ? Self.maybe($0.row.account.flatMap { desk.accounts[$0] }) : .null }
        ask("gncEntryGetBillAccount", Line.self) { $0.fits(false) ? Self.maybe($0.row.account.flatMap { desk.accounts[$0] }) : .null }
        ask("gncEntryGetInvDiscount", Line.self) { $0.row.discount.map { Self.value($0.amount) } ?? none }
        ask("gncEntryGetInvDiscountType", Line.self) { .int($0.row.discount?.isPercent == false ? 1 : 2) }
        ask("gncEntryGetInvDiscountHow", Line.self) { line in
            switch line.row.discount?.order {
            case .together: .int(2)
            case .afterTax: .int(3)
            default: .int(1)
            }
        }
        // The side that nobody uses is always ready for a tax.
        for (name, isForCustomer) in [("Inv", true), ("Bill", false)] {
            ask("gncEntryGet\(name)Taxable", Line.self) { .bool($0.fits(isForCustomer) ? $0.row.tax != nil : true) }
            ask("gncEntryGet\(name)TaxIncluded", Line.self) { .bool($0.fits(isForCustomer) && $0.row.tax?.isIncluded == true) }
            ask("gncEntryGet\(name)TaxTable", Line.self) { line in
                line.fits(isForCustomer) ? Self.maybe(line.row.tax.flatMap { tax in desk.trade.tables.first { $0.row.guid == tax.table } }) : .null
            }
        }
        ask("gncEntryGetBillable", Line.self) { .bool($0.row.isCharged) }
        ask("gncEntryGetBillPayment", Line.self) { .int($0.row.isByCard ? 2 : 1) }
        ask("gncEntryGetInvoice", Line.self) { $0.fits(true) ? .thing($0.invoice) : .null }
        ask("gncEntryGetBill", Line.self) { $0.fits(false) ? .thing($0.invoice) : .null }
        machine.define("gncEntryDiscountHowToString", 1, 1) { values, _ in
            let place = try SchemeBuiltins.int(values[0], "gncEntryDiscountHowToString")
            return .text((1...3).contains(place) ? ["PRETAX", "SAMETIME", "POSTTAX"][place - 1] : "")
        }
        machine.define("gncEntryGetPrice", 3, 3) { values, _ in
            let line = try Self.thing(values[0], Line.self, "gncEntryGetPrice")
            return line.fits(values[1].isTrue) ? Self.value(line.row.price) : none
        }
        machine.define("gncEntryGetDocQuantity", 2, 2) { values, _ in
            let quantity = try Self.thing(values[0], Line.self, "gncEntryGetDocQuantity").row.quantity
            return Self.value(values[1].isTrue ? quantity.negated() : quantity)
        }
        let tables = Dictionary(desk.book.trade.taxes.map { ($0.guid, $0) }) { first, _ in first }
        /// By itself, with or without what it is made cheaper by.
        func worked(_ line: Line, isFull: Bool = false) throws -> WorkedLines {
            var row = line.row
            if isFull { row.discount = nil }
            return try WorkedLines([row], coins: Money.coins(of: line.invoice.row.currency)) { tables[$0] }
        }
        func sum(_ shares: [Money]) -> Money { shares.reduce(.zero) { (try? Money.add($0, $1)) ?? $0 } }
        /// entry, to the cent, for a customer, on a credit note
        let amounts: [(String, (Line) throws -> Money)] = [
            ("Value", { try worked($0).nets.first ?? .zero }), ("TaxValue", { try sum(worked($0).lineTaxes) }),
            ("DiscountValue", { try Money.add(worked($0, isFull: true).nets.first ?? .zero, (worked($0).nets.first ?? .zero).negated()) }),
        ]
        for (name, amount) in amounts {
            for (kind, count) in [("Doc", 4), ("Bal", 3)] {
                let whole = "gncEntryGet" + kind + name
                machine.define(whole, count, count) { values, _ in
                    let line = try Self.thing(values[0], Line.self, whole)
                    guard line.fits(values[2].isTrue) else { return none }
                    let found = try amount(line)
                    // In the books a customer's line is income, which has a minus.
                    return Self.value(count == 4 ? values[3].isTrue ? found.negated() : found : line.invoice.row.kind == .invoice ? found.negated() : found)
                }
            }
        }
        machine.define("gncEntryGetDocTaxValues", 3, 3) { values, _ in
            let line = try Self.thing(values[0], Line.self, "gncEntryGetDocTaxValues")
            guard line.fits(values[1].isTrue) else { return .null }
            return .list(try worked(line).taxes.compactMap { tax in
                desk.accounts[tax.account].map { .pair(SchemePair(.thing($0), Self.value(values[2].isTrue ? tax.amount.negated() : tax.amount))) }
            })
        }
    }

    private func owners() {
        let desk = desk
        typealias Owner = SchemeOwner
        machine.define("gncOwnerNew", 0, 0) { _, _ in .thing(Owner(nil)) }
        machine.define("gncOwnerFree", 1, 1) { _, _ in .unspecified }
        machine.define("%owner?", 1, 1) { values, _ in .bool(Self.maybe(values[0], Owner.self) != nil) }
        for name in ["Owner", "Customer", "Vendor", "Employee", "Job"] {
            let start = "gnc" + name
            ask(start + "GetName", Owner.self, or: .text("")) { .text($0.title) }
            ask(start + "GetID", Owner.self, or: .text("")) { .text($0.number) }
            ask(start + "GetActive", Owner.self, or: .bool(false)) { .bool($0.isActive) }
            ask(start + "ReturnGUID", Owner.self) { .text($0.guid) }
            ask(start + "GetNotes", Owner.self, or: .text("")) { .text($0.partner?.fields.notes ?? "") }
            ask(start + "GetAddr", Owner.self) { .thing(SchemeAddress($0.partner)) }
            ask(start + "GetCurrency", Owner.self) { .thing($0.partner.map { desk.commodity(CommodityRef(space: "CURRENCY", id: $0.currency)) } ?? desk.currency) }
            ask(start + "GetTerms", Owner.self) { owner in Self.maybe(desk.trade.terms.first { $0.row.guid == owner.partner?.terms }) }
            machine.define(start + "Equal", 2, 2) { values, _ in .bool(values[0].isEqual(values[1])) }
        }
        ask("gncCustomerGetCredit", Owner.self) { Self.value($0.partner?.fields.extras?.credit ?? .zero) }
        ask("gncCustomerGetDiscount", Owner.self) { Self.value($0.partner?.fields.extras?.discount ?? .zero) }
        ask("gncCustomerGetShipAddr", Owner.self) { .thing(SchemeAddress($0.partner)) }
        ask("gncJobGetReference", Owner.self) { .text($0.job?.reference ?? "") }
        ask("gncJobGetOwner", Owner.self) { .thing(Owner($0.partner.map(Owner.Who.partner))) }
        ask("gncOwnerGetType", Owner.self, or: .int(0)) { .int($0.type) }
        ask("gncOwnerGetTypeString", Owner.self) { .text([2: "Customer", 3: "Job", 4: "Vendor", 5: "Employee"][$0.type] ?? "Undefined") }
        ask("gncOwnerIsValid", Owner.self, or: .bool(false)) { .bool($0.who != nil) }
        ask("gncOwnerGetEndOwner", Owner.self) { owner in .thing(owner.job == nil ? owner : Owner(owner.partner.map(Owner.Who.partner))) }
        for (name, type) in [("Customer", 2), ("Job", 3), ("Vendor", 4), ("Employee", 5)] { ask("gncOwnerGet" + name, Owner.self) { $0.type == type ? .thing($0) : .null } }
        machine.define("gncOwnerGetOwnerFromTxn", 2, 2) { values, _ in
            let entry = try Self.thing(values[0], SchemeEntry.self, "gncOwnerGetOwnerFromTxn"), owner = try Self.thing(values[1], Owner.self, "gncOwnerGetOwnerFromTxn")
            guard let found = desk.trade.ownerOf[entry.row.guid] else { return .bool(false) }
            owner.who = found.who
            return .bool(true)
        }
        // GnuCash finds one only for money that was paid ahead, and the invoice is what names the others.
        machine.define("gncOwnerGetOwnerFromLot", 2, 2) { values, _ in
            _ = try Self.thing(values[0], SchemeLot.self, "gncOwnerGetOwnerFromLot")
            return .bool(false)
        }
        machine.define("gncOwnerCopy", 2, 2) { values, _ in
            try Self.thing(values[1], Owner.self, "gncOwnerCopy").who = try Self.thing(values[0], Owner.self, "gncOwnerCopy").who
            return .unspecified
        }
        machine.define("gncOwnerGetBalanceInCurrency", 2, 2) { values, machine in
            let owner = try Self.thing(values[0], Owner.self, "gncOwnerGetBalanceInCurrency"), unit = try Self.thing(values[1], SchemeCommodity.self, "gncOwnerGetBalanceInCurrency")
            var sum = SchemeValue.int(0)
            for invoice in desk.trade.invoices where invoice.row.posted != nil && (invoice.owner.isSame(owner) || invoice.row.partner.description == owner.guid) {
                let own = desk.commodity(CommodityRef(space: "CURRENCY", id: invoice.row.currency))
                guard let rate = machine.value(of: "%rate"), case let one = try machine.call(rate, [.thing(own), .thing(unit), .bool(false)]), one.isTrue else { continue }
                let part = try Self.convert(SchemeNumbers.work(.multiply, Self.value(invoice.row.open), one, "balance"), to: unit.fraction, how: 7)
                sum = try SchemeNumbers.work(.add, sum, part, "balance")
            }
            return sum
        }
        let parts: [(String, (Partner) -> String)] = [
            // An employee's own name stands there too.
            ("Name", { $0.kind == .voucher ? $0.fields.name : $0.fields.contact }), ("Phone", \.fields.phone), ("Email", \.fields.email), ("Fax", { $0.fields.extras?.fax ?? "" }),
            ("Addr1", { $0.fields.address.first ?? "" }), ("Addr2", { $0.fields.address.dropFirst().first ?? "" }), ("Addr3", { $0.fields.address.dropFirst(2).first ?? "" }),
            ("Addr4", { $0.fields.address.dropFirst(3).first ?? "" }),
        ]
        for (name, part) in parts { ask("gncAddressGet" + name, SchemeAddress.self, or: .text("")) { .text($0.partner.map(part) ?? "") } }
    }

    // MARK: Budgets

    func plans() {
        let desk = desk
        typealias Plan = SchemeBudget
        // Which one is the usual one is not in the file, and GnuCash takes any.
        machine.define("gnc-budget-get-default", 1, 1) { _, _ in Self.maybe(desk.trade.budgets.min { $0.row.guid < $1.row.guid }) }
        machine.define("gnc-budget-lookup", 2, 2) { values, _ in
            let guid = values[0].displayed
            return Self.maybe(desk.trade.budgets.first { $0.row.guid.description == guid })
        }
        ask("gnc-budget-get-name", Plan.self, or: .text("")) { .text($0.row.name) }
        ask("gnc-budget-get-description", Plan.self, or: .text("")) { .text($0.row.description) }
        ask("gnc-budget-get-guid", Plan.self, or: .text("")) { .text($0.row.guid.description) }
        ask("gnc-budget-get-num-periods", Plan.self, or: .int(0)) { .int($0.row.periods.count) }
        func period(_ values: [SchemeValue], _ place: Int, _ name: String) throws -> (plan: SchemeBook.Budget, number: Int) {
            let plan = try Self.thing(values[0], Plan.self, name), number = try SchemeBuiltins.int(values[place], name)
            return (plan.row, number)
        }
        for (name, isEnd) in [("gnc-budget-get-period-start-date", false), ("gnc-budget-get-period-end-date", true)] {
            machine.define(name, 2, 2) { values, _ in
                if case .null = values[0] { return .int(0) }
                let (plan, number) = try period(values, 1, name)
                guard plan.periods.indices.contains(number) else { throw SchemeError.range(name, values[1]) }
                // Each ends a second before the next one begins.
                return .int((SchemeDates.time(isEnd ? plan.periods[number].to : plan.periods[number].from) ?? 0) - (isEnd ? 1 : 0))
            }
        }
        machine.define("gnc-budget-is-account-period-value-set", 3, 3) { values, _ in
            if case .null = values[0] { return .bool(false) }
            let (plan, number) = try period(values, 2, "budget"), account = try Self.thing(values[1], SchemeAccount.self, "budget")
            return .bool(plan.amounts[account.row.guid]?[number] != nil)
        }
        machine.define("gnc-budget-get-account-period-value", 3, 3) { values, _ in
            if case .null = values[0] { return .int(0) }
            let (plan, number) = try period(values, 2, "budget"), account = try Self.thing(values[1], SchemeAccount.self, "budget")
            return Self.value(plan.amounts[account.row.guid]?[number] ?? .zero)
        }
        machine.define("gnc-budget-get-account-period-note", 3, 3) { values, _ in
            if case .null = values[0] { return .text("") }
            let (plan, number) = try period(values, 2, "budget"), account = try Self.thing(values[1], SchemeAccount.self, "budget")
            return .text(plan.notes[account.row.guid]?[number] ?? "")
        }
        machine.define("gnc-budget-get-account-period-actual-value", 3, 3) { values, _ in
            if case .null = values[0] { return .int(0) }
            let (plan, number) = try period(values, 2, "budget"), account = try Self.thing(values[1], SchemeAccount.self, "budget")
            guard plan.periods.indices.contains(number), let from = SchemeDates.time(plan.periods[number].from), let to = SchemeDates.time(plan.periods[number].to) else { return .int(0) }
            return try ([account] + account.descendants).filter { $0.row.commodity == account.row.commodity }.reduce(.int(0)) { sum, one in
                let now = Self.last(one, to - 1)?.balance(.all) ?? .int(0), before = Self.last(one, from - 1)?.balance(.all) ?? .int(0)
                return try SchemeNumbers.work(.add, sum, SchemeNumbers.work(.subtract, now, before, "budget"), "budget")
            }
        }
    }
}
