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
        #expect(cents(taxed.total) == 108_25 && taxed.open == taxed.total && taxed.lines[0].hasTaxOrDiscount)
        #expect(credit.isCreditNote && cents(credit.total) == -25_00 && credit.open == credit.total)
        #expect(all["1003"]?.posted == nil && all["B1"]?.kind == .bill && all["B1"]?.open.num == 0)
        #expect(try await store.partners(.invoice).first?.fields.address.first == "1 Hill Rd")
        #expect(try await store.partners(.bill).map(\.fields.name) == ["Paper House"])
        await store.close()
    }
}
