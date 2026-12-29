// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Invoices and bills in euros in a book in dollars. E1 and B1 were posted and paid by GnuCash itself (`scripts/make-currency-business-fixture.py`),
/// E2 and B2 are the same as drafts.
@Suite("Invoices in other currencies")
struct CurrencyBusinessTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private let ids = SystemIDGenerator()

    private struct Desk {
        let store: BookStore, url: URL
        let accounts: [String: Guid]

        func account(_ name: String) throws -> Guid { try #require(accounts[name]) }
        func document(_ number: String) async throws -> BusinessDocument { try #require(try await store.documents().first { $0.number == number }) }
    }

    private func desk() async throws -> Desk {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("euros-\(UUID().uuidString).gnucash")
        try FileManager.default.copyItem(at: Self.root.appendingPathComponent("Fixtures/books/currency-business-desktop.gnucash"), to: url)
        let store = try BookStore(url: url)
        var accounts: [String: Guid] = [:]
        for account in try await store.accounts() { accounts[account.name] = account.guid }
        return Desk(store: store, url: url, accounts: accounts)
    }

    private func money(_ cents: Int64) throws -> Money { try Money(num: cents, denom: 100) }
    private func cents(_ money: Money?) -> Int64? { money.map { $0.normalized().num * (100 / $0.normalized().denom) } }

    /// "EUR 2026-03-01: Sales -9999 -11499", without a name for which of the two it is.
    private func entries(_ desk: Desk, of found: BusinessDocument) async throws -> [String] {
        let names = Dictionary(uniqueKeysWithValues: desk.accounts.map { ($0.value, $0.key) })
        let wanted = Set([found.transaction].compactMap(\.self) + found.payments.map(\.id))
        var lines: [String] = []
        for one in try await desk.store.transactions() where wanted.contains(one.guid) {
            let code = try await desk.store.currency(of: one.guid) ?? ""
            for side in one.splits {
                lines.append("\(code) \(one.date.prefix(10)): \(names[side.accountGuid] ?? "") \(cents(side.value) ?? 0) \(cents(side.quantity ?? side.value) ?? 0)")
            }
        }
        return lines.sorted()
    }

    private func payment(_ desk: Desk, _ cents: Int64, _ day: String, from account: String, paid: Int64? = nil) throws -> PaymentDetails {
        .init(id: ids.guid(), amount: try money(cents), day: day, account: try desk.account(account), paid: try paid.map(money))
    }

    @Test("GnuCash's own are understood in euros")
    func reading() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let one = try await desk.document("E1"), bill = try await desk.document("B1")
        #expect(one.currency == "EUR" && cents(one.total) == 209_99 && cents(one.open) == 59_99)
        #expect(one.payments.map { cents($0.amount) } == [100_00, 50_00])
        #expect(cents(bill.total) == 109_99 && cents(bill.open) == 59_99)
        let report = try await desk.store.partyReport(on: one.partner, from: "2026-01-01", to: "2026-12-31")
        #expect(report.lines.map { cents($0.balance) } == [209_99, 109_99, 59_99])
        let summary = try await desk.store.customerSummary(from: "2026-01-01", to: "2026-12-31")
        // 100.00 euros at $1.15, and $114.99.
        #expect(cents(summary.rows.first?.sales) == 229_99)
    }

    @Test("posted and paid here, they are what GnuCash makes of them")
    func same() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        var one = try await desk.document("E2"), bill = try await desk.document("B2")
        try await desk.store.post(document: one.id, on: "2026-03-01", due: "2026-03-31", account: desk.account("Receivable EUR"), ids: ids)
        try await desk.store.post(document: bill.id, on: "2026-03-01", due: "2026-03-31", account: desk.account("Payable EUR"), ids: ids)
        for (id, kind, details) in [
            (one.id, "Receivable EUR", try payment(desk, 100_00, "2026-03-20", from: "Bank", paid: 120_00)),
            (one.id, "Receivable EUR", try payment(desk, 50_00, "2026-03-21", from: "Euro bank")),
            (bill.id, "Payable EUR", try payment(desk, 50_00, "2026-03-20", from: "Bank", paid: 60_00)),
        ] {
            try await desk.store.settle(document: id, details, holder: desk.account(kind), ids: ids)
        }
        (one, bill) = (try await desk.document("E2"), try await desk.document("B2"))
        let known = try await desk.document("E1"), knownBill = try await desk.document("B1")
        #expect(cents(one.open) == 59_99)
        #expect(try await entries(desk, of: one) == entries(desk, of: known))
        #expect(try await entries(desk, of: bill) == entries(desk, of: knownBill))
        // What was paid is a price of that day.
        #expect(try await desk.store.rate(of: "EUR", in: "USD", on: "2026-03-20") == Money(num: 6, denom: 5))
    }

    @Test("without a word on what was paid, the price of the day counts; without a price, nothing is posted")
    func prices() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let one = try await desk.document("E2"), holder = try desk.account("Receivable EUR")
        await #expect(throws: BusinessError.wrongAccount) {
            try await desk.store.post(document: one.id, on: "2026-03-01", due: "2026-03-31", account: desk.account("Receivable"), ids: ids)
        }
        for price in try await desk.store.prices() { try await desk.store.deletePrice(price.guid) }
        await #expect(throws: BusinessError.noPrice(of: "EUR", in: "USD")) {
            try await desk.store.post(document: one.id, on: "2026-03-01", due: "2026-03-31", account: holder, ids: ids)
        }
        #expect(try await desk.document("E2").posted == nil)
        let euro = CommodityRef(space: "CURRENCY", id: "EUR"), dollar = CommodityRef(space: "CURRENCY", id: "USD")
        _ = try await desk.store.createPrice(.init(commodity: euro, currency: dollar, date: "2026-03-02", type: "last", value: money(110)), ids: ids)
        try await desk.store.post(document: one.id, on: "2026-03-01", due: "2026-03-31", account: holder, ids: ids)
        // All of it and ten euros more, from dollars.
        var details = try payment(desk, 219_99, "2026-03-05", from: "Bank")
        details.keepsRest = true
        try await desk.store.settle(document: one.id, details, holder: holder, ids: ids)
        let paid = try await desk.document("E2"), ahead = try await desk.store.ahead()
        #expect(paid.open.num == 0)
        #expect(ahead.map(\.currency) == ["EUR"])
        #expect(ahead.map { cents($0.amount) } == [10_00])
        // 241.989 dollars.
        let transactions = try await desk.store.transactions()
        let entry = try #require(transactions.first { $0.guid == details.id }), bank = try desk.account("Bank")
        #expect(cents(entry.splits.first { $0.accountGuid == bank }?.value) == 241_99)
        #expect(try entry.splits.reduce(Money.zero) { try Money.add($0, $1.value) }.num == 0)

        // Six of the ten euros pay the next one.
        let next = try await desk.store.saveDraft(
            .invoice, .init(partner: one.partner, opened: "2026-04-01", lines: [
                .init(day: "2026-04-01", text: "More", quantity: money(1_00), price: money(6_00), account: desk.account("Euro sales")),
            ]), as: ids.guid(), ids: ids)
        #expect(try await desk.store.document(next).currency == "EUR")
        try await desk.store.post(document: next, on: "2026-04-01", due: "2026-04-30", account: holder, ids: ids)
        try await desk.store.useAhead(for: next, on: "2026-04-02", ids: ids)
        #expect(try await desk.store.document(next).open.num == 0)
        #expect(try await desk.store.ahead().map { cents($0.amount) } == [4_00])
        let after = try #require(try await desk.store.transactions().first { $0.guid == details.id })
        #expect(try after.splits.reduce(Money.zero) { try Money.add($0, $1.value) }.num == 0)
        try await desk.store.takeBack(payment: details.id, ids: ids)
        #expect(try await cents(desk.document("E2").open) == 209_99)
    }

    @Test("a customer gets a currency, and keeps it for what is there already")
    func customers() async throws {
        let desk = try await desk()
        defer { try? FileManager.default.removeItem(at: desk.url) }
        let id = try await desk.store.addPartner(.invoice, .init(name: "Client in London"), currency: "GBP", ids: ids)
        #expect(try await desk.store.partners(.invoice).first { $0.id == id }?.currency == "GBP")
        let kunde = try #require(try await desk.store.partners(.invoice).first { $0.fields.name == "Kunde" })
        #expect(kunde.currency == "EUR")
        try await desk.store.changePartner(kunde.id, kunde.fields, currency: "USD")
        let draft = try await desk.document("E2")
        #expect(draft.currency == "EUR")
        try await desk.store.saveDraft(.invoice, .init(partner: kunde.id, number: "E2", opened: draft.opened, lines: draft.lines), as: draft.id, ids: ids)
        #expect(try await desk.document("E2").currency == "EUR")
        let new = try await desk.store.saveDraft(.invoice, .init(partner: kunde.id, opened: "2026-05-01", lines: draft.lines), as: ids.guid(), ids: ids)
        #expect(try await desk.store.document(new).currency == "USD")
    }
}
