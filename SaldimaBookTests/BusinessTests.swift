// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Invoices and bills. `scripts/desktop-check.py` asks GnuCash itself about them too.
@Suite("Invoices and bills")
struct BusinessTests {
    private let ids = SystemIDGenerator()

    private struct Desk {
        let store: BookStore, url: URL
        let receivable: Guid, payable: Guid, bank: Guid, fees: Guid, supplies: Guid
    }

    private func money(_ cents: Int64) throws -> Money { try Money(num: cents, denom: 100) }

    private func cents(_ money: Money?) -> Int64? { money.map { $0.num * (100 / $0.denom) } }

    private func desk() async throws -> Desk {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("business-\(UUID().uuidString).gnucash")
        try BookWriter.create(at: url, template: BookTemplates.personal, ids: ids)
        let store = try BookStore(url: url)
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let all = flat(try await store.accounts()).filter { !$0.placeholder && $0.children.isEmpty }
        func first(_ type: String) throws -> Guid { try #require(all.first { $0.accountType == type }?.guid) }
        return Desk(
            store: store, url: url,
            receivable: try await store.createAccount(.init(name: "Accounts Receivable", type: .receivable), ids: ids),
            payable: try await store.createAccount(.init(name: "Accounts Payable", type: .payable), ids: ids),
            bank: try first("BANK"), fees: try first("INCOME"), supplies: try first("EXPENSE"))
    }

    private func line(_ text: String, _ quantity: Int64, _ price: Int64, _ account: Guid?) throws -> DocumentLine {
        .init(day: "2027-01-05", text: text, quantity: try money(quantity), price: try money(price), account: account)
    }

    private func invoice(_ desk: Desk, _ lines: [DocumentLine], _ kind: BusinessKind = .invoice) async throws -> Guid {
        let partner = try await desk.store.addPartner(kind, .init(name: "Example Client & Co"), ids: ids)
        return try await desk.store.saveDraft(
            kind, .init(partner: partner, number: "1001", opened: "2027-01-05", lines: lines), as: ids.guid(), ids: ids)
    }

    private func balance(_ desk: Desk, _ account: Guid) async throws -> Int64 {
        try await desk.store.transactions().flatMap(\.splits).filter { $0.accountGuid == account }.reduce(0) {
            $0 + $1.value.num * (100 / $1.value.denom)
        }
    }

    @Test("a draft touches no account; posted, it is owed; paid in two parts, it is done")
    func life() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("Representation", 150, 200_00, desk.fees), line("Copies", 300, 33, desk.fees)])
        var found = try await desk.store.document(id)
        #expect(found.posted == nil && cents(found.total) == 300_99 && found.open.num == 0)
        #expect(found.lines.map(\.text) == ["Representation", "Copies"])
        #expect(try await desk.store.transactions().isEmpty)

        try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.receivable) == 300_99)
        #expect(try await balance(desk, desk.fees) == -300_99)
        try await desk.store.pay(document: id, money(100_00), on: "2027-01-20", account: desk.bank, number: "77", ids: ids)
        await #expect(throws: BusinessError.tooMuch) {
            try await desk.store.pay(document: id, money(201_00), on: "2027-01-21", account: desk.bank, ids: ids)
        }
        try await desk.store.pay(document: id, money(200_99), on: "2027-01-25", account: desk.bank, ids: ids)

        // As someone else would find it.
        await desk.store.close()
        let again = try BookStore(url: desk.url)
        found = try await again.document(id)
        #expect(found.posted == "2027-01-06" && found.due == "2027-02-05" && found.open.num == 0 && cents(found.total) == 300_99)
        #expect(found.payments.map(\.day) == ["2027-01-20", "2027-01-25"])
        #expect(found.payments.map { cents($0.amount) } == [100_00, 200_99])
        let posting = try #require(found.transaction)
        #expect(try await again.readOnlyReason(of: posting) != nil)
        await #expect(throws: BusinessError.nothingToPay) {
            try await again.pay(document: id, money(1), on: "2027-01-26", account: desk.bank, ids: ids)
        }
    }

    @Test("a bill turns every sign")
    func bill() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("Paper", 200, 12_50, desk.supplies)], .bill)
        try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.payable, ids: ids)
        #expect(try await balance(desk, desk.payable) == -25_00)
        #expect(try await balance(desk, desk.supplies) == 25_00)
        #expect(try await cents(desk.store.document(id).open) == 25_00)
        try await desk.store.pay(document: id, money(25_00), on: "2027-01-09", account: desk.bank, ids: ids)
        #expect(try await balance(desk, desk.bank) == -25_00)
        #expect(try await desk.store.document(id).open.num == 0)
    }

    /// Each of these was put to GnuCash 5.5.
    @Test("each line is rounded by itself, and half a cent goes up", arguments: [
        ([(150, 33_33)], 50_00), ([(150, 33_33), (150, 33_33)], 100_00), ([(50, 1), (50, 1)], 2), ([(150, 33_31)], 49_97),
        ([(-150, 33_33), (100, 100_00)], 50_00),
    ] as [([(Int64, Int64)], Int64)])
    func rounding(lines: [(Int64, Int64)], total: Int64) async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, lines.map { try line("x", $0.0, $0.1, desk.fees) })
        try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.receivable) == total)
        #expect(try await balance(desk, desk.fees) == -total)
    }

    @Test("taking it back leaves nothing in the accounts, but not while it is paid")
    func unpost() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("Work", 100, 10_00, desk.fees)])
        try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.receivable, ids: ids)
        let payment = try await desk.store.pay(document: id, money(4_00), on: "2027-01-20", account: desk.bank, ids: ids)
        await #expect(throws: BusinessError.hasPayments) { try await desk.store.unpost(document: id) }
        await #expect(throws: BusinessError.posted) { try await desk.store.deleteDraft(id) }
        try await desk.store.deleteTransaction(payment)
        #expect(try await cents(desk.store.document(id).open) == 10_00)
        try await desk.store.unpost(document: id)
        #expect(try await desk.store.transactions().isEmpty)
        let xml = try #require(BookText.xml(of: Data(contentsOf: desk.url)))
        #expect(!xml.contains("<gnc:lot") && !xml.contains("invoice:post") && !xml.contains("act:lots"))
        try await desk.store.deleteDraft(id)
        #expect(try await desk.store.documents().isEmpty)
        #expect(try !#require(BookText.xml(of: Data(contentsOf: desk.url))).contains("GncEntry"))
    }

    @Test("a changed draft keeps what desktop GnuCash put there")
    func change() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("One", 100, 1_00, desk.fees), line("Two", 100, 2_00, desk.fees)])
        await desk.store.close()
        let xml = try #require(BookText.xml(of: Data(contentsOf: desk.url)))
            .replacing("<entry:description>Two", with: "<entry:notes>from the desktop</entry:notes><entry:description>Two")
        try Data(xml.utf8).write(to: desk.url)
        let store = try BookStore(url: desk.url)
        let old = try await store.document(id)
        var two = old.lines[1]
        two.price = try money(3_00)
        let more = try line("Zero", 100, 5_00, desk.fees)
        try await store.saveDraft(
            .invoice, .init(partner: old.partner, number: "1001", opened: "2027-01-07", notes: "Thanks <3", lines: [two, more]),
            as: id, ids: ids)
        let new = try await BookStore(url: desk.url).document(id)
        #expect(new.lines.map(\.text) == ["Two", "Zero"] && cents(new.total) == 8_00)
        #expect(new.lines[0].guid == old.lines[1].guid && new.opened == "2027-01-07" && new.notes == "Thanks <3")
        #expect(try #require(BookText.xml(of: Data(contentsOf: desk.url))).contains("from the desktop"))
    }

    @Test("transactions stand before invoices in the file, or GnuCash cannot tie them together")
    func order() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("Work", 100, 10_00, desk.fees)])
        try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.receivable, ids: ids)
        try await desk.store.pay(document: id, money(10_00), on: "2027-01-20", account: desk.bank, ids: ids)
        let xml = try #require(BookText.xml(of: Data(contentsOf: desk.url)))
        let last = try #require(xml.range(of: "<gnc:transaction ", options: .backwards)), first = try #require(xml.range(of: "<gnc:Gnc"))
        #expect(last.lowerBound < first.lowerBound)
    }

    @Test("numbers go on where GnuCash left off, past any that were given by hand")
    func numbers() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let one = try await desk.store.addPartner(.invoice, .init(name: "A"), ids: ids)
        _ = try await desk.store.addPartner(.invoice, .init(name: "B"), number: "000041", ids: ids)
        _ = try await desk.store.addPartner(.invoice, .init(name: "C"), ids: ids)
        #expect(try await desk.store.partners(.invoice).map(\.number) == ["000001", "000041", "000042"])
        for _ in 0..<2 {
            try await desk.store.saveDraft(.invoice, .init(partner: one, opened: "2027-01-05", lines: []), as: ids.guid(), ids: ids)
        }
        #expect(Set(try await desk.store.documents().map(\.number)) == ["000001", "000002"])
        await #expect(throws: BusinessError.partnerInUse) { try await desk.store.deletePartner(one) }
        let xml = try #require(BookText.xml(of: Data(contentsOf: desk.url)))
        #expect(xml.components(separatedBy: "<slot:key>counters</slot:key>").count == 2)
    }

    @Test("what cannot be posted is refused, and nothing is written")
    func refusals() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let empty = try await invoice(desk, []), loose = try await invoice(desk, [line("x", 100, 1_00, nil)])
        let before = try Data(contentsOf: desk.url)
        for (id, account, error) in [
            (empty, desk.receivable, BusinessError.noLines), (loose, desk.receivable, .lineWithoutAccount),
            (loose, desk.bank, .wrongAccount), (loose, desk.payable, .wrongAccount),
        ] {
            await #expect(throws: error) {
                try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: account, ids: ids)
            }
        }
        #expect(try Data(contentsOf: desk.url) == before)
    }

    @Test("with terms, they say when it is due")
    func terms() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let partner = try await desk.store.addPartner(.invoice, .init(name: "A"), ids: ids)
        for (term, due) in [
            (BillTermDraft(name: "Net 30", type: .days, dueDays: 30), "2026-07-14"),
            (BillTermDraft(name: "Proximo 20/19", type: .proximo, dueDays: 20, cutoffDay: 19), "2026-07-20"),
        ] {
            let terms = try await desk.store.createBillTerm(term, ids: ids)
            let id = try await desk.store.saveDraft(
                .invoice, .init(partner: partner, opened: "2026-06-14", terms: terms, lines: [line("x", 100, 1_00, desk.fees)]),
                as: ids.guid(), ids: ids)
            await #expect(throws: BillTermEditError.billTermInUse) { try await desk.store.deleteBillTerm(terms) }
            try await desk.store.post(document: id, on: "2026-06-14", due: "2099-01-01", account: desk.receivable, ids: ids)
            #expect(try await desk.store.document(id).due == due)
        }
    }

    private func rate(_ desk: Desk, _ hundredths: Int64, into account: Guid, as guid: Guid? = nil) async throws -> Guid {
        let guid = guid ?? ids.guid()
        try await desk.store.saveTaxTable(guid, name: "State", [.init(accountGuid: account, type: .percent, amount: money(hundredths))])
        return guid
    }

    @Test("sales tax goes to its own account, and a new rate leaves what is posted alone")
    func salesTax() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let holder = try await desk.store.createAccount(.init(name: "Sales tax", type: .liability), ids: ids)
        let table = try await rate(desk, 8_25, into: holder)
        var taxed = try line("Goods", 100, 100_00, desk.fees)
        taxed.tax = LineTax(table: table)
        taxed.discount = LineDiscount(amount: try money(10_00), isPercent: true)
        let id = try await invoice(desk, [taxed, line("Work", 100, 50_00, desk.fees)])
        let draft = try await desk.store.document(id)
        #expect(cents(draft.total) == 147_43 && draft.lines.first?.discount == taxed.discount && draft.lines.first?.tax == taxed.tax)
        #expect(try await desk.store.taxTables().map(\.refcount) == [1])
        await #expect(throws: BusinessError.taxInUse) { try await desk.store.deleteTaxTable(table) }

        try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.receivable, ids: ids)
        #expect(try await balance(desk, holder) == -7_43)
        #expect(try await balance(desk, desk.fees) == -140_00)
        #expect(try await balance(desk, desk.receivable) == 147_43)
        let tables = try await desk.store.taxTables(), hidden = try #require(tables.first { $0.invisible })
        #expect(tables.count == 2 && hidden.parent == table && tables.first { $0.guid == table }?.refcount == 0)

        _ = try await rate(desk, 9_00, into: holder, as: table)
        let posted = try await desk.store.document(id)
        #expect(cents(posted.worked?.total) == 147_43 && cents(posted.total) == 147_43)
        // The next one gets the new rate, and a hidden copy of its own.
        let partner = posted.partner
        var next = try line("Goods", 100, 100_00, desk.fees)
        next.tax = LineTax(table: table, isIncluded: true)
        let second = try await desk.store.saveDraft(
            .invoice, .init(partner: partner, number: "1002", opened: "2027-01-07", lines: [next]), as: ids.guid(), ids: ids)
        try await desk.store.post(document: second, on: "2027-01-07", due: "2027-02-05", account: desk.receivable, ids: ids)
        #expect(try await balance(desk, holder) == -15_69)
        #expect(try await desk.store.taxTables().count { $0.invisible } == 2)
        // GnuCash wants them side by side in the file.
        let plain = try Gzip.inflate(Data(contentsOf: desk.url))
        let kinds = String(decoding: plain, as: UTF8.self).split(separator: "<gnc:Gnc").dropFirst().map { $0.prefix { $0.isLetter } }
        let places = kinds.indices.filter { kinds[$0] == "TaxTable" || kinds[$0] == "TaxTableEntry" }
        #expect(places.count == 6 && places.last.map { $0 - (places.first ?? 0) } == 5)
        // Taken back, it can be chosen again. The first one keeps its old rate.
        try await desk.store.unpost(document: second)
        #expect(try await desk.store.document(second).lines.first?.tax?.table == table)
        try await desk.store.unpost(document: id)
        #expect(try await desk.store.document(id).lines.first?.tax?.table == hidden.guid)
        #expect(try await cents(desk.store.document(id).total) == 147_43)
    }

    @Test("on the cash basis, a part paid is a part of the tax too")
    func partOfTheTax() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(true)
        let holder = try await desk.store.createAccount(.init(name: "Sales tax", type: .liability), ids: ids)
        var taxed = try line("Goods", 100, 100_00, desk.fees)
        taxed.tax = LineTax(table: try await rate(desk, 10_00, into: holder))
        let id = try await invoice(desk, [taxed])
        try await desk.store.settle(document: id, details(desk, 33_00, "2027-02-10"), holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == -30_00)
        #expect(try await balance(desk, holder) == -3_00)
        #expect(try await cents(desk.store.document(id).total) == 77_00)
        try await desk.store.settle(document: id, details(desk, 77_00, "2027-03-10"), holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == -100_00)
        #expect(try await balance(desk, holder) == -10_00)
        #expect(try await balance(desk, desk.receivable) == 0)
    }

    private func credit(_ desk: Desk, _ cents: Int64, of partner: Guid, _ number: String = "CN1") async throws -> Guid {
        try await desk.store.saveDraft(
            .invoice, .init(
                partner: partner, number: number, opened: "2027-01-08", lines: [line("Back", -100, cents, desk.fees)], isCreditNote: true),
            as: ids.guid(), ids: ids)
    }

    @Test("a credit note is taken off an invoice, the rest is given back, and both can be undone")
    func creditNote() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("Goods", 100, 100_00, desk.fees)])
        let partner = try await desk.store.document(id).partner
        let note = try await credit(desk, 130_00, of: partner)
        #expect(try await desk.store.document(note).isCreditNote)
        for one in [id, note] {
            try await desk.store.post(document: one, on: "2027-01-08", due: "2027-01-08", account: desk.receivable, ids: ids)
        }
        #expect(try await balance(desk, desk.receivable) == -30_00)
        #expect(try await balance(desk, desk.fees) == 30_00)
        let use = ids.guid()
        for _ in 0..<2 {
            try await desk.store.use(credit: note, for: id, on: "2027-01-09", as: use, holder: desk.receivable, ids: ids)
        }
        let paid = try await desk.store.document(id), left = try await desk.store.document(note)
        #expect(paid.open.num == 0 && cents(left.open) == -30_00)
        #expect(paid.payments.map(\.account) == [nil] && cents(paid.payments.first?.amount) == 100_00)
        #expect(try await balance(desk, desk.receivable) == -30_00)

        try await desk.store.settle(document: note, details(desk, 30_00, "2027-01-10"), holder: desk.receivable, ids: ids)
        #expect(try await desk.store.document(note).open.num == 0)
        #expect(try await balance(desk, desk.bank) == -30_00)
        #expect(try await balance(desk, desk.receivable) == 0)
        #expect(try await desk.store.takeBack(payment: use, ids: ids) == .deleted)
        #expect(try await cents(desk.store.document(id).open) == 100_00)
        #expect(try await cents(desk.store.document(note).open) == -100_00)
        await #expect(throws: BusinessError.unknownDocument) {
            try await desk.store.use(credit: id, for: note, on: "2027-01-09", as: ids.guid(), holder: desk.receivable, ids: ids)
        }
    }

    @Test("on the cash basis, a credit note that is used for an invoice earns and costs nothing")
    func creditOnCash() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(true)
        let id = try await invoice(desk, [line("Goods", 100, 100_00, desk.fees)])
        let note = try await credit(desk, 30_00, of: desk.store.document(id).partner)
        let use = ids.guid()
        try await desk.store.use(credit: note, for: id, on: "2027-01-09", as: use, holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == 0)
        #expect(try await balance(desk, desk.receivable) == 0)
        #expect(try await cents(desk.store.document(id).total) == 70_00)
        try await desk.store.settle(document: id, details(desk, 70_00, "2027-02-10"), holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == -70_00)
        #expect(try await balance(desk, desk.receivable) == 0)
        // The rest was paid on top of it.
        await #expect(throws: BusinessError.paidLater) { try await desk.store.takeBack(payment: use, ids: ids) }

        // A part given back counts for that part only.
        let other = try await credit(desk, 50_00, of: desk.store.document(id).partner, "CN2")
        let back = try details(desk, 20_00, "2027-03-01")
        try await desk.store.settle(document: other, back, holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == -50_00)
        #expect(try await cents(desk.store.document(other).total) == -30_00)
        try await desk.store.takeBack(payment: back.id, ids: ids)
        #expect(try await balance(desk, desk.fees) == -70_00)
        #expect(try await cents(desk.store.document(other).total) == -50_00)
    }

    private func openInvoice(_ desk: Desk, _ number: String, _ cents: Int64, for partner: Guid, isPosted: Bool = true) async throws -> Guid {
        let id = try await desk.store.saveDraft(
            .invoice, .init(partner: partner, number: number, opened: "2027-02-01", lines: [line("More", 100, cents, desk.fees)]), as: ids.guid(), ids: ids)
        if isPosted { try await desk.store.post(document: id, on: "2027-02-01", due: "2027-03-01", account: desk.receivable, ids: ids) }
        return id
    }

    @Test("what is paid ahead stays with the customer, pays the next two invoices, and is all undone together")
    func ahead() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("Goods", 100, 100_00, desk.fees)]), partner = try await desk.store.document(id).partner
        try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.receivable, ids: ids)
        var payment = try details(desk, 150_00, "2027-01-20")
        await #expect(throws: BusinessError.tooMuch) {
            try await desk.store.settle(document: id, details(desk, 150_00, "2027-01-20"), holder: desk.receivable, ids: ids)
        }
        payment.keepsRest = true
        try await desk.store.settle(document: id, payment, holder: desk.receivable, ids: ids)
        #expect(try await desk.store.document(id).open.num == 0)
        #expect(try await cents(desk.store.document(id).payments.first?.amount) == 100_00)
        #expect(try await desk.store.ahead() == [.init(partner: partner, kind: .invoice, amount: Money(num: 50, denom: 1), currency: "USD")])
        #expect(try await balance(desk, desk.receivable) == -50_00)
        #expect(try await balance(desk, desk.bank) == 150_00)

        let second = try await openInvoice(desk, "1002", 30_00, for: partner), third = try await openInvoice(desk, "1003", 40_00, for: partner)
        try await desk.store.useAhead(for: second, on: "2027-02-02", ids: ids)
        #expect(try await desk.store.document(second).open.num == 0)
        #expect(try await cents(desk.store.ahead().first?.amount) == 20_00)
        try await desk.store.useAhead(for: third, on: "2027-02-02", ids: ids)
        #expect(try await cents(desk.store.document(third).open) == 20_00)
        #expect(try await desk.store.ahead().isEmpty)
        #expect(try await desk.store.document(third).payments.map(\.id) == [payment.id])
        #expect(try await balance(desk, desk.receivable) == 20_00)
        await #expect(throws: BusinessError.nothingToPay) { try await desk.store.useAhead(for: third, on: "2027-02-03", ids: ids) }

        try await desk.store.takeBack(payment: payment.id, ids: ids)
        #expect(try await balance(desk, desk.bank) == 0)
        #expect(try await balance(desk, desk.receivable) == 170_00)
        #expect(try await desk.store.ahead().isEmpty)
    }

    @Test("on the cash basis, money paid ahead is income once an invoice uses it")
    func aheadOnCash() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(true)
        let id = try await invoice(desk, [line("Goods", 100, 100_00, desk.fees)]), partner = try await desk.store.document(id).partner
        var payment = try details(desk, 150_00, "2027-01-20", isCleared: true)
        payment.keepsRest = true
        try await desk.store.settle(document: id, payment, holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == -100_00)
        let next = try await openInvoice(desk, "1002", 80_00, for: partner, isPosted: false)
        try await desk.store.useAhead(for: next, on: "2027-02-02", ids: ids)
        #expect(try await balance(desk, desk.fees) == -150_00)
        #expect(try await balance(desk, desk.receivable) == 0)
        #expect(try await cents(desk.store.document(next).total) == 30_00)
        try await desk.store.takeBack(payment: payment.id, ids: ids)
        #expect(try await balance(desk, desk.fees) == 0)
        #expect(try await balance(desk, desk.bank) == 0)
        #expect(try await cents(desk.store.document(next).total) == 80_00)
        #expect(try await cents(desk.store.document(id).total) == 100_00)
    }

    @Test("a posted invoice keeps its terms when they change")
    func frozenTerms() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let terms = ids.guid()
        try await desk.store.saveBillTerm(terms, .init(name: "Net", type: .days, dueDays: 10))
        let partner = try await desk.store.addPartner(.invoice, .init(name: "A"), ids: ids)
        try await desk.store.changePartner(partner, .init(name: "A"), terms: .some(terms))
        #expect(try await desk.store.partners(.invoice).first?.terms == terms)
        func draft(_ number: String) async throws -> Guid {
            try await desk.store.saveDraft(
                .invoice, .init(partner: partner, number: number, opened: "2027-01-05", terms: terms, lines: [line("x", 100, 1_00, desk.fees)]),
                as: ids.guid(), ids: ids)
        }
        let first = try await draft("1"), second = try await draft("2")
        // The customer and both drafts.
        #expect(try await desk.store.billTerm(terms)?.refcount == 3)
        #expect(try await desk.store.document(first).due == "2027-01-15")
        try await desk.store.post(document: first, on: "2027-01-06", due: "2099-01-01", account: desk.receivable, ids: ids)
        try await desk.store.saveBillTerm(terms, .init(name: "Net", type: .days, dueDays: 20))
        let posted = try await desk.store.document(first), hidden = try #require(posted.terms)
        #expect(posted.due == "2027-01-16" && hidden != terms)
        #expect(try await desk.store.billTerm(hidden).map { $0.invisible && $0.parent == terms && $0.dueDays == 10 } == true)
        #expect(try await desk.store.billTerm(terms)?.refcount == 2)
        #expect(try await desk.store.document(second).due == "2027-01-25")
        await #expect(throws: BillTermEditError.billTermInUse) { try await desk.store.deleteBillTerm(terms) }
        try await desk.store.unpost(document: first)
        #expect(try await desk.store.document(first).terms == hidden)
        try await desk.store.changePartner(partner, .init(name: "A"), terms: .some(nil))
        #expect(try await desk.store.partners(.invoice).first?.terms == nil)
    }

    @Test("days written by GnuCash in any part of the world", arguments: [
        ("2027-01-05 06:00:00 +0000", "2027-01-05"), ("2027-01-04 23:00:00 +0000", "2027-01-05"),
        ("2027-01-05 10:59:00 +0000", "2027-01-05"), ("2026-12-31 13:00:00 +0000", "2027-01-01"), ("2027-01-05", "2027-01-05"),
    ])
    func days(moment: String, day: String) { #expect(XMLBookDocument.day(moment) == day) }

    /// Written by GnuCash 5.5 itself: see `Fixtures/books/README.md`.
    @Test("a book with invoices from desktop GnuCash is read right")
    func desktop() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/books/business-desktop.gnucash")
        let store = try BookStore(url: url)
        let all = Dictionary(uniqueKeysWithValues: try await store.documents().map { ($0.number, $0) })
        #expect(all.count == 5)
        let paid = try #require(all["1001"]), taxed = try #require(all["1002"]), credit = try #require(all["CN1"])
        #expect(paid.open.num == 0 && cents(paid.total) == 350_99 && paid.payments.count == 2 && paid.due == "2027-02-04")
        #expect(paid.posted == "2027-01-05" && paid.lines.map(\.text) == ["Copies", "More work", "Representation"])
        #expect(cents(taxed.total) == 108_25 && taxed.open == taxed.total && taxed.lines[0].tax != nil && taxed.worked?.total == taxed.total)
        #expect(credit.isCreditNote && cents(credit.total) == -25_00 && credit.open == credit.total)
        #expect(all["1003"]?.posted == nil && all["B1"]?.kind == .bill && all["B1"]?.open.num == 0)
        #expect(try await store.partners(.invoice).first?.fields.address.first == "1 Hill Rd")
        #expect(try await store.partners(.bill).map(\.fields.name) == ["Paper House"])
        await store.close()
    }

    @Test("an invoice for a job is the customer's, posted, paid in part, or turned back into a draft")
    func jobs() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let partner = try await desk.store.addPartner(.invoice, .init(name: "Example & Sons"), ids: ids), other = try await desk.store.addPartner(.invoice, .init(name: "B"), ids: ids)
        var job = Job(id: ids.guid(), kind: .invoice, partner: partner, name: "Roof & walls", reference: "PO 77")
        await #expect(throws: BusinessError.nameMissing) { try await desk.store.saveJob(.init(id: ids.guid(), kind: .invoice, partner: partner, name: "")) }
        await #expect(throws: BusinessError.unknownPartner) { try await desk.store.saveJob(.init(id: ids.guid(), kind: .bill, partner: partner, name: "A")) }
        try await desk.store.saveJob(job)
        job.number = "000001"
        #expect(try await desk.store.jobs() == [job])
        // As GnuCash 5.5 writes one.
        let xml = try #require(BookText.xml(of: Data(contentsOf: desk.url))).replacing(#/>\s+</#, with: "><")
        #expect(xml.contains("<job:id>000001</job:id><job:name>Roof &amp; walls</job:name><job:reference>PO 77</job:reference><job:owner version=\"2.0.0\"><owner:type>gncCustomer</owner:type><owner:id type=\"guid\">\(partner.rawValue)</owner:id></job:owner><job:active>1</job:active></gnc:GncJob>"))

        let id = ids.guid(), lines = [try line("Shingles", 100, 500_00, desk.fees)]
        await #expect(throws: BusinessError.unknownJob) {
            try await desk.store.saveDraft(.invoice, .init(partner: other, opened: "2027-01-05", lines: lines, job: .some(job.id)), as: id, ids: ids)
        }
        try await desk.store.saveDraft(.invoice, .init(partner: partner, opened: "2027-01-05", lines: lines, job: .some(job.id)), as: id, ids: ids)
        let made = try await desk.store.document(id)
        #expect(made.job == job.id && made.partner == partner)
        await #expect(throws: BusinessError.jobInUse) { try await desk.store.deleteJob(job.id) }
        await #expect(throws: BusinessError.partnerInUse) { try await desk.store.deletePartner(partner) }
        await #expect(throws: BusinessError.jobInUse) { try await desk.store.saveJob(.init(id: job.id, kind: .invoice, partner: other, name: "Roof")) }
        // Whoever says nothing about it leaves it alone, and another customer has other jobs.
        try await desk.store.saveDraft(.invoice, .init(partner: partner, opened: "2027-01-06", lines: lines), as: id, ids: ids)
        #expect(try await desk.store.document(id).job == job.id)
        try await desk.store.saveDraft(.invoice, .init(partner: other, opened: "2027-01-06", lines: lines), as: id, ids: ids)
        #expect(try await desk.store.document(id).job == nil)
        try await desk.store.saveDraft(.invoice, .init(partner: partner, opened: "2027-01-06", lines: lines, job: .some(job.id)), as: id, ids: ids)

        job.isActive = false
        job.name = "Roof"
        try await desk.store.saveJob(job)
        #expect(try await desk.store.jobs() == [job])
        // A part that is paid belongs to the same job.
        try await desk.store.setCashBasis(true)
        try await desk.store.settle(document: id, details(desk, 200_00, "2027-02-10"), holder: desk.receivable, ids: ids)
        #expect(try await desk.store.documents().map(\.job) == [job.id, job.id])
        try await desk.store.saveJob(.init(id: ids.guid(), kind: .invoice, partner: partner, name: "Another"))
        let second = try #require(await desk.store.jobs().first { $0.id != job.id })
        #expect(second.number == "000002")
        try await desk.store.deleteJob(second.id)
        #expect(try await desk.store.jobs().map(\.id) == [job.id])
        try await desk.store.saveDraft(.invoice, .init(partner: partner, opened: "2027-01-06", lines: desk.store.document(id).lines, job: .some(nil)), as: id, ids: ids)
        #expect(try await desk.store.document(id).job == nil)
    }

    // MARK: Vouchers

    private func spent(_ text: String, _ price: Int64, _ desk: Desk, card: Bool, quantity: Int64 = 100, tax: LineTax? = nil) throws -> DocumentLine {
        .init(day: "2027-01-05", text: text, quantity: try money(quantity), price: try money(price), account: desk.supplies, tax: tax, isByCard: card)
    }

    private struct Posted: Equatable { let account: Guid, cents: Int64 }

    /// The numbers are what GnuCash 5.5 posted for the same lines.
    @Test("what an employee paid is owed, and what the card paid is on the card, as GnuCash posts it")
    func vouchers() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let card = try await desk.store.createAccount(.init(name: "Company card", type: .credit), ids: ids)
        let holder = try await desk.store.createAccount(.init(name: "Tax", type: .liability), ids: ids), table = ids.guid()
        try await desk.store.saveTaxTable(table, name: "Texas", [.init(accountGuid: holder, type: .percent, amount: money(8_25))])
        await #expect(throws: BusinessError.wrongAccount) { try await desk.store.addPartner(.voucher, .init(name: "A", card: desk.bank), ids: ids) }
        let pat = try await desk.store.addPartner(.voucher, .init(name: "Pat Example", address: ["1 Main St"], card: card), ids: ids)
        let bare = try await desk.store.addPartner(.voucher, .init(name: "No Card"), ids: ids)
        #expect(try await desk.store.partners(.voucher).map(\.number) == ["000002", "000001"])
        #expect(try await desk.store.partners(.voucher).last?.fields == .init(name: "Pat Example", address: ["1 Main St", "", "", ""], card: card, rate: .zero, hours: .zero))

        func posted(_ partner: Guid, _ lines: [DocumentLine]) async throws -> (BusinessDocument, [Posted]) {
            let id = ids.guid()
            try await desk.store.saveDraft(.voucher, .init(partner: partner, opened: "2027-01-05", lines: lines), as: id, ids: ids)
            try await desk.store.post(document: id, on: "2027-01-06", due: "2027-01-06", account: desk.payable, ids: ids)
            let made = try await desk.store.document(id), transactions = try await desk.store.transactions()
            let found = try #require(transactions.first { $0.guid == made.transaction })
            return (made, found.splits.map { Posted(account: $0.accountGuid, cents: $0.value.num * (100 / $0.value.denom)) }.sorted { ($0.cents, $0.account.rawValue) < ($1.cents, $1.account.rawValue) })
        }
        let (mixed, all) = try await posted(pat, [
            spent("card, tax on top", 33_33, desk, card: true, tax: .init(table: table, isIncluded: false)),
            spent("own, tax on top", 11_11, desk, card: false, tax: .init(table: table, isIncluded: false)),
            spent("card, tax in it", 27_77, desk, card: true, tax: .init(table: table, isIncluded: true)), spent("a cent", 1, desk, card: true),
        ])
        #expect(all == [
            .init(account: card, cents: -33_33), .init(account: card, cents: -25_65), .init(account: desk.payable, cents: -16_89),
            .init(account: card, cents: -1), .init(account: holder, cents: 5_78), .init(account: desk.supplies, cents: 70_10),
        ])
        #expect(mixed.kind == .voucher && mixed.number == "000001" && cents(mixed.total) == 75_88 && cents(mixed.open) == 16_89 && cents(mixed.card) == 58_99)
        let (whole, sides) = try await posted(pat, [spent("card", 50_00, desk, card: true)])
        #expect(whole.open.num == 0 && sides.map(\.cents) == [-50_00, 0, 50_00])
        let (owed, both) = try await posted(bare, [spent("card", 50_00, desk, card: true), spent("own", 7_00, desk, card: false)])
        #expect(cents(owed.open) == 57_00 && owed.card.num == 0 && both.map(\.cents) == [-57_00, 57_00])
        let (back, given) = try await posted(pat, [spent("own", 50_00, desk, card: false), spent("back", 20_00, desk, card: true, quantity: -100)])
        #expect(cents(back.open) == 50_00 && given.map(\.cents) == [-50_00, 20_00, 30_00])

        let xml = try #require(BookText.xml(of: Data(contentsOf: desk.url))).replacing(#/>\s+</#, with: "><")
        #expect(xml.contains("<employee:username>Pat Example</employee:username><employee:id>000001</employee:id><employee:addr version=\"2.0.0\"><addr:name>Pat Example</addr:name><addr:addr1>1 Main St</addr:addr1></employee:addr><employee:active>1</employee:active>"))
        #expect(xml.contains("<employee:ccard type=\"guid\">\(card.rawValue)</employee:ccard></gnc:GncEmployee>"))
        #expect(xml.contains("<entry:b-pay>CARD</entry:b-pay>") && xml.contains("Expense 000001"))

        // The card's statement is done, so its charges stay.
        let transactions = try await desk.store.transactions()
        let charge = try #require(transactions.first { $0.guid == whole.transaction }), side = try #require(charge.splits.first { $0.accountGuid == card }?.guid)
        try await desk.store.unpost(document: back.id)
        #expect(try await balance(desk, card) == -58_99 - 50_00)
        try await desk.store.setSplitReconcileState(transactionGuid: charge.guid, splitGuid: side, state: "y", reconcileDate: "2027-01-31")
        await #expect(throws: BusinessError.reconciled) { try await desk.store.unpost(document: whole.id) }
    }

    @Test("on the cash basis, a voucher counts when the employee gets the money, and one that a card paid in parts is paid back at once")
    func voucherCash() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let card = try await desk.store.createAccount(.init(name: "Company card", type: .credit), ids: ids)
        let pat = try await desk.store.addPartner(.voucher, .init(name: "Pat", card: card), ids: ids)
        try await desk.store.setCashBasis(true)
        let id = ids.guid(), own = ids.guid()
        try await desk.store.saveDraft(
            .voucher, .init(partner: pat, opened: "2027-01-05", lines: [spent("own", 30_00, desk, card: false), spent("card", 20_00, desk, card: true)]), as: id, ids: ids)
        try await desk.store.saveDraft(.voucher, .init(partner: pat, opened: "2027-01-05", lines: [spent("own", 30_00, desk, card: false)]), as: own, ids: ids)
        #expect(cents(try await desk.store.document(id).toPay) == 30_00)
        await #expect(throws: BusinessError.partlyByCard) { try await desk.store.settle(document: id, details(desk, 10_00, "2027-02-01"), holder: desk.payable, ids: ids) }
        await #expect(throws: BusinessError.tooMuch) { try await desk.store.settle(document: id, details(desk, 50_00, "2027-02-01"), holder: desk.payable, ids: ids) }
        let paid = try await desk.store.settle(document: id, details(desk, 30_00, "2027-02-01"), holder: desk.payable, ids: ids)
        #expect(try await balance(desk, desk.supplies) == 50_00)
        #expect(try await balance(desk, card) == -20_00)
        #expect(try await balance(desk, desk.bank) == -30_00)
        #expect(try await balance(desk, desk.payable) == 0)
        try await desk.store.takeBack(payment: paid, ids: ids)
        #expect(try await balance(desk, desk.supplies) == 0)
        #expect(try await balance(desk, card) == 0)
        try await desk.store.settle(document: own, details(desk, 10_00, "2027-02-02"), holder: desk.payable, ids: ids)
        #expect(try await balance(desk, desk.supplies) == 10_00)
        #expect(cents(try await desk.store.document(own).toPay) == 20_00)
    }

    // MARK: Costs that a customer pays for

    @Test("a line of a bill goes on the customer's invoice, stays on the bill, and comes back")
    func costs() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let customer = try await desk.store.addPartner(.invoice, .init(name: "Example Client"), ids: ids), other = try await desk.store.addPartner(.invoice, .init(name: "B"), ids: ids)
        let vendor = try await desk.store.addPartner(.bill, .init(name: "Paper House"), ids: ids), job = ids.guid(), bill = ids.guid()
        try await desk.store.saveJob(.init(id: job, kind: .invoice, partner: customer, name: "Roof"))
        func bought(_ text: String, _ quantity: Int64, _ price: Int64, isCharged: Bool) throws -> DocumentLine {
            .init(day: "2027-01-05", text: text, quantity: try money(quantity), price: try money(price), account: desk.supplies, isCharged: isCharged)
        }
        let lines = [try bought("Ours", 100, 10_00, isCharged: false), try bought("Theirs", 300, 30_00, isCharged: true), try bought("Waits", 200, 20_00, isCharged: true)]
        await #expect(throws: BusinessError.unknownPartner) {
            try await desk.store.saveDraft(.bill, .init(partner: vendor, opened: "2027-01-05", lines: lines, chargeTo: .some(vendor)), as: bill, ids: ids)
        }
        try await desk.store.saveDraft(.bill, .init(partner: vendor, opened: "2027-01-05", lines: lines, chargeTo: .some(job)), as: bill, ids: ids)
        #expect(try await desk.store.document(bill).chargeTo == job)
        await #expect(throws: BusinessError.partnerInUse) { try await desk.store.deletePartner(customer) }
        await #expect(throws: BusinessError.jobInUse) { try await desk.store.deleteJob(job) }
        // A draft is no cost yet.
        #expect(try await desk.store.costs().isEmpty)
        try await desk.store.post(document: bill, on: "2027-01-06", due: "2027-02-05", account: desk.payable, ids: ids)
        let waiting = try await desk.store.costs()
        #expect(Set(waiting.map(\.line.text)) == ["Theirs", "Waits"] && waiting.allSatisfy { $0.customer == customer && $0.job == job && $0.document == bill })
        var taken = try #require(waiting.first { $0.line.text == "Theirs" }?.line)
        #expect(cents(taken.price) == 30_00)

        // With a price and an account of its own there. What it is stays as the bill says it.
        (taken.price, taken.account, taken.text) = (try money(45_00), desk.fees, "Changed")
        let invoice = ids.guid()
        await #expect(throws: BusinessError.unknownPartner) {
            try await desk.store.saveDraft(.invoice, .init(partner: other, opened: "2027-01-07", lines: [taken]), as: invoice, ids: ids)
        }
        try await desk.store.saveDraft(.invoice, .init(partner: customer, opened: "2027-01-07", lines: [taken, line("Work", 100, 100_00, desk.fees)]), as: invoice, ids: ids)
        var made = try await desk.store.document(invoice), source = try await desk.store.document(bill)
        #expect(cents(made.total) == 235_00 && made.lines.map(\.text) == ["Theirs", "Work"] && made.lines[0].other == bill)
        #expect(cents(source.total) == 140_00 && source.lines.map(\.text) == ["Ours", "Theirs", "Waits"] && source.lines[1].other == invoice)
        #expect(try await desk.store.costs().map(\.line.text) == ["Waits"])
        let xml = try #require(BookText.xml(of: Data(contentsOf: desk.url))).replacing(#/>\s+</#, with: "><")
        // In the order in which GnuCash 5.5 writes one.
        #expect(xml.contains("<entry:bill type=\"guid\">\(bill.rawValue)</entry:bill><entry:billable>1</entry:billable><entry:billto version=\"2.0.0\"><owner:type>gncJob</owner:type><owner:id type=\"guid\">\(job.rawValue)</owner:id></entry:billto><entry:b-taxable>0<"))
        #expect(xml.contains("</invoice:currency><invoice:billto version=\"2.0.0\"><owner:type>gncJob<"))

        try await desk.store.post(document: invoice, on: "2027-01-07", due: "2027-02-06", account: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == -235_00)
        #expect(try await balance(desk, desk.supplies) == 140_00)
        // The bill cannot be changed under it, and the invoice gives the line back.
        try await desk.store.unpost(document: bill)
        await #expect(throws: BusinessError.onInvoice) { try await desk.store.deleteDraft(bill) }
        await #expect(throws: BusinessError.onInvoice) { try await desk.store.saveDraft(.bill, .init(partner: vendor, opened: "2027-01-05", lines: lines), as: bill, ids: ids) }
        try await desk.store.unpost(document: invoice)
        made = try await desk.store.document(invoice)
        try await desk.store.saveDraft(.invoice, .init(partner: customer, opened: "2027-01-07", lines: [made.lines[1]]), as: invoice, ids: ids)
        source = try await desk.store.document(bill)
        #expect(source.lines.count == 3 && source.lines.allSatisfy { $0.other == nil } && cents(source.total) == 140_00)
        try await desk.store.setCashBasis(true)
        let again = try await desk.store.costs()
        #expect(again.count == 2 && again.compactMap { cents($0.line.price) }.sorted() == [20_00, 30_00])
        try await desk.store.saveDraft(.invoice, .init(partner: customer, opened: "2027-01-07", lines: again.map(\.line)), as: invoice, ids: ids)
        try await desk.store.deleteDraft(invoice)
        #expect(try await desk.store.document(bill).lines.count == 3)
        // Nobody pays for it any more.
        try await desk.store.saveDraft(.bill, .init(partner: vendor, opened: "2027-01-05", lines: desk.store.document(bill).lines, chargeTo: .some(nil)), as: bill, ids: ids)
        #expect(try await desk.store.costs().isEmpty)
        try await desk.store.deleteJob(job)
        try await desk.store.deletePartner(customer)
    }

    // MARK: The cash basis

    private func details(_ desk: Desk, _ cents: Int64, _ day: String, existing: Guid? = nil, isCleared: Bool = false) throws -> PaymentDetails {
        .init(id: ids.guid(), amount: try money(cents), day: day, account: desk.bank, isCleared: isCleared, existing: existing)
    }

    @Test("on the cash basis an unpaid invoice is no income, and a paid one is on the day of the payment")
    func cash() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await invoice(desk, [line("Tax return", 100, 300_00, desk.fees)])
        #expect(try await desk.store.isCashBasis() == nil)
        await #expect(throws: BusinessError.notPosted) {
            try await desk.store.settle(document: id, details(desk, 300_00, "2027-02-10"), holder: desk.receivable, ids: ids)
        }
        try await desk.store.setCashBasis(true)
        await #expect(throws: BusinessError.tooMuch) {
            try await desk.store.settle(document: id, details(desk, 300_01, "2027-02-10"), holder: desk.receivable, ids: ids)
        }
        #expect(try await desk.store.transactions().isEmpty)
        let payment = try details(desk, 300_00, "2027-02-10")
        try await desk.store.settle(document: id, payment, holder: desk.receivable, ids: ids)
        // Trying again pays once.
        try await desk.store.settle(document: id, payment, holder: desk.receivable, ids: ids)
        let again = try BookStore(url: desk.url), found = try await again.document(id)
        #expect(try await again.isCashBasis() == true)
        #expect(found.posted == "2027-02-10" && found.open.num == 0 && found.payments.map(\.day) == ["2027-02-10"])
        let income = try await again.transactions().filter { $0.splits.contains { $0.accountGuid == desk.fees } }
        #expect(income.map { String($0.date.prefix(10)) } == ["2027-02-10"])
        #expect(try await balance(desk, desk.bank) == 300_00)
        #expect(try await balance(desk, desk.receivable) == 0)

        #expect(try await desk.store.takeBack(payment: payment.id, ids: ids) == .deleted)
        #expect(try await desk.store.transactions().isEmpty)
        #expect(try await desk.store.document(id).posted == nil)
    }

    @Test("a part that is paid counts by itself, split over the categories, and the rest waits")
    func parts() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(true)
        let other = try await desk.store.createAccount(.init(name: "Copies", type: .income), ids: ids)
        let id = try await invoice(desk, [line("Tax return", 100, 200_00, desk.fees), line("Copies", 100, 100_00, other)])
        let first = try details(desk, 100_00, "2027-02-10"), second = try details(desk, 50_00, "2027-03-10"), last = try details(desk, 150_00, "2028-01-02")
        try await desk.store.settle(document: id, first, holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.fees) == -66_67)
        #expect(try await balance(desk, other) == -33_33)
        #expect(try await balance(desk, desk.receivable) == 0)
        #expect(try await cents(desk.store.document(id).total) == 200_00)
        try await desk.store.settle(document: id, second, holder: desk.receivable, ids: ids)
        #expect(try await desk.store.documents().map(\.number).sorted() == ["1001", "1001-1", "1001-2"])
        try await desk.store.settle(document: id, last, holder: desk.receivable, ids: ids)
        // To the cent, and each in its own year.
        #expect(try await balance(desk, desk.fees) == -200_00)
        #expect(try await balance(desk, other) == -100_00)
        #expect(try await balance(desk, desk.bank) == 300_00)
        let late = try await desk.store.transactions().filter { $0.date >= "2028" }.flatMap(\.splits)
        #expect(late.filter { $0.accountGuid != desk.bank && $0.accountGuid != desk.receivable }.reduce(0) { $0 + (cents($1.value) ?? 0) } == -150_00)

        // Backwards, and never out of order.
        await #expect(throws: BusinessError.paidLater) { try await desk.store.takeBack(payment: first.id, ids: ids) }
        for payment in [last, first, second] { try await desk.store.takeBack(payment: payment.id, ids: ids) }
        let found = try await desk.store.document(id)
        #expect(try await desk.store.transactions().isEmpty)
        #expect(try await desk.store.documents().count == 1)
        #expect(found.lines.map(\.text) == ["Tax return", "Copies"] && cents(found.total) == 300_00)
    }

    @Test("one deposit pays three invoices, the last in part, and gives all of them back", arguments: [true, false])
    func several(isCash: Bool) async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(isCash)
        let partner = try await desk.store.addPartner(.invoice, .init(name: "Example Client & Co"), ids: ids)
        var all: [Guid] = []
        for (number, price) in [("1001", Int64(100_00)), ("1002", 50_00), ("1003", 80_00)] {
            let id = try await desk.store.saveDraft(
                .invoice, .init(partner: partner, number: number, opened: "2027-01-05", lines: [line("Work", 100, price, desk.fees)]),
                as: ids.guid(), ids: ids)
            if !isCash { try await desk.store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: desk.receivable, ids: ids) }
            all.append(id)
        }
        func opens() async throws -> [Int64?] {
            var opens: [Int64?] = []
            for id in all {
                let found = try await desk.store.document(id)
                opens.append(cents(found.posted == nil ? found.total : found.open))
            }
            return opens
        }
        // More than all of them, or enough without the last, is a mistake.
        await #expect(throws: BusinessError.tooMuch) {
            try await desk.store.settle(documents: all, details(desk, 230_01, "2027-02-10"), holder: desk.receivable, ids: ids)
        }
        await #expect(throws: BusinessError.nothingToPay) {
            try await desk.store.settle(documents: all, details(desk, 150_00, "2027-02-10"), holder: desk.receivable, ids: ids)
        }
        #expect(try await opens() == [100_00, 50_00, 80_00])
        #expect(try await balance(desk, desk.bank) == 0)

        let payment = try details(desk, 180_00, "2027-02-10")
        for _ in 1...2 { try await desk.store.settle(documents: all, payment, holder: desk.receivable, ids: ids) }
        #expect(try await opens() == [0, 0, 50_00])
        #expect(try await balance(desk, desk.bank) == 180_00)
        #expect(try await balance(desk, desk.receivable) == (isCash ? 0 : 50_00))
        #expect(try await balance(desk, desk.fees) == (isCash ? -180_00 : -230_00))
        // The bank sees one deposit.
        let deposit = try #require(try await desk.store.transactions().first { $0.guid == payment.id })
        #expect(deposit.splits.count == 4 && deposit.splits.count { $0.accountGuid == desk.bank } == 1)
        let again = try BookStore(url: desk.url)
        #expect(try await again.document(all[0]).payments.map { cents($0.amount) } == [100_00])

        #expect(try await desk.store.takeBack(payment: payment.id, ids: ids) == .deleted)
        #expect(try await opens() == [100_00, 50_00, 80_00])
        #expect(try await desk.store.documents().count == 3)
        #expect(try await balance(desk, desk.bank) == 0)
    }

    @Test("a payment for several that a statement was reconciled with stays, as the income of each")
    func severalKept() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(true)
        let other = try await desk.store.createAccount(.init(name: "Copies", type: .income), ids: ids)
        let partner = try await desk.store.addPartner(.invoice, .init(name: "Client"), ids: ids)
        var all: [Guid] = []
        for (price, account) in [(Int64(100_00), desk.fees), (50_00, other)] {
            all.append(try await desk.store.saveDraft(
                .invoice, .init(partner: partner, opened: "2027-01-05", lines: [line("Work", 100, price, account)]), as: ids.guid(), ids: ids))
        }
        let payment = try details(desk, 150_00, "2027-02-10")
        try await desk.store.settle(documents: all, payment, holder: desk.receivable, ids: ids)
        let side = try #require(try await desk.store.transactions().first { $0.guid == payment.id }?.splits.first { $0.accountGuid == desk.bank }?.guid)
        try await desk.store.setSplitReconcileState(transactionGuid: payment.id, splitGuid: side, state: "y", reconcileDate: "2027-02-28")
        #expect(try await desk.store.takeBack(payment: payment.id, ids: ids) == .kept)
        #expect(try await balance(desk, desk.bank) == 150_00)
        #expect(try await balance(desk, desk.fees) == -100_00)
        #expect(try await balance(desk, other) == -50_00)
        #expect(try await balance(desk, desk.receivable) == 0)
        for id in all { #expect(try await desk.store.document(id).posted == nil) }
    }

    @Test("a draft keeps the day on which it is due, in the file too")
    func dueDay() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let partner = try await desk.store.addPartner(.invoice, .init(name: "Client"), ids: ids), id = ids.guid()
        var fields = BookStore.DocumentFields(
            partner: partner, number: "1001", opened: "2027-01-05", due: "2027-01-20", lines: [try line("Work", 100, 10_00, desk.fees)])
        try await desk.store.saveDraft(.invoice, fields, as: id, ids: ids)
        let again = try BookStore(url: desk.url)
        #expect(try await again.document(id).due == "2027-01-20")
        fields.due = "soon"
        let wrong = fields
        await #expect(throws: JournalError.invalidDate) { try await desk.store.saveDraft(.invoice, wrong, as: id, ids: ids) }
        fields.due = nil
        try await desk.store.saveDraft(.invoice, fields, as: id, ids: ids)
        #expect(try await desk.store.document(id).due == nil)
    }

    @Test("a payment that is in the book already becomes the invoice's, and income is not counted twice", arguments: [true, false])
    func adopted(isCash: Bool) async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(isCash)
        func post(_ day: String, _ cents: Int64, from: Guid) async throws -> Guid {
            let id = ids.guid()
            _ = try await desk.store.post(
                date: day, description: "ZELLE FROM EXAMPLE", splits: [
                    StoredSplit(accountGuid: desk.bank, value: try money(cents)), StoredSplit(accountGuid: from, value: try money(-cents)),
                ], number: "", notes: "", as: id, ids: ids)
            return id
        }
        let paid = try await post("2027-02-10", 300_00, from: desk.fees)
        let early = try await post("2026-11-10", 300_00, from: desk.fees), more = try await post("2027-02-11", 300_01, from: desk.fees)
        let transfer = try await post("2027-02-12", 300_00, from: desk.receivable)
        let id = try await invoice(desk, [line("Tax return", 100, 300_00, desk.fees)])
        if !isCash { try await desk.store.post(document: id, on: "2027-01-05", due: "2027-02-05", account: desk.receivable, ids: ids) }
        #expect(try await desk.store.possiblePayments(for: id).map(\.transaction) == [paid])
        for wrong in [more, transfer] {
            await #expect(throws: BusinessError.self) {
                try await desk.store.settle(document: id, details(desk, 1, "2027-01-01", existing: wrong), holder: desk.receivable, ids: ids)
            }
        }
        let before = try await balance(desk, desk.bank)
        // The amount and the day are the transaction's own.
        try await desk.store.settle(document: id, details(desk, 1, "2027-01-01", existing: paid), holder: desk.receivable, ids: ids)
        #expect(try await balance(desk, desk.bank) == before)
        #expect(try await balance(desk, desk.fees) == -900_01)
        let found = try await desk.store.document(id)
        #expect(found.open.num == 0 && found.payments.map(\.id) == [paid] && found.posted == (isCash ? "2027-02-10" : "2027-01-05"))

        #expect(try await desk.store.takeBack(payment: paid, ids: ids) == .kept)
        #expect(try await balance(desk, desk.bank) == before)
        #expect(try await desk.store.transactions().first { $0.guid == paid }?.lots.isEmpty == true)
        #expect(try await balance(desk, desk.fees) == (isCash ? -900_01 : -1_200_01))
        #expect(try await desk.store.possiblePayments(for: id).map(\.transaction).contains(paid))
        _ = early
    }

    @Test("a payment that a statement was reconciled with stays in the bank account")
    func reconciled() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        try await desk.store.setCashBasis(true)
        let id = try await invoice(desk, [line("Paper", 100, 25_00, desk.supplies)], .bill)
        let payment = try details(desk, 25_00, "2027-02-10", isCleared: true)
        try await desk.store.settle(document: id, payment, holder: desk.payable, ids: ids)
        let side = try #require(try await desk.store.transactions().first { $0.guid == payment.id }?.splits.first { $0.accountGuid == desk.bank })
        #expect(side.reconcileState == "c" && cents(side.value) == -25_00)
        try await desk.store.setSplitReconcileState(transactionGuid: payment.id, splitGuid: try #require(side.guid), state: "y", reconcileDate: "2027-02-28")
        #expect(try await desk.store.takeBack(payment: payment.id, ids: ids) == .kept)
        #expect(try await balance(desk, desk.bank) == -25_00)
        #expect(try await balance(desk, desk.supplies) == 25_00)
        #expect(try await desk.store.transactions().flatMap(\.splits).contains { $0.accountGuid == desk.bank && $0.reconcileState == "y" })
    }
}
