// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// What GnuCash 5.16 drew, from scripts/currency-plan-answers.py, and what it entered.
@Suite("Sales tax, the forecast and plans in other currencies")
struct CurrencyPlanTests {
    private struct Case: Decodable {
        let book: String, report: String, from: String, to: String
        let accounts: [String: [String]]
        let rows: [[ChartReportTests.Cell]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func cases(_ report: String) throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/currency-plans.json"))).filter { $0.report == report }
    }

    private func open(_ name: String) throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(name).gnucash")) }

    private func ids(_ store: BookStore) async throws -> [String: Guid] {
        let names = try await store.reportBook().names()
        return Dictionary(names.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
    }

    @Test("the sales tax statement takes the price of the day of each entry")
    func tax() async throws {
        let cases = try cases("Income and GST Statement")
        #expect(cases.count == 4)
        for one in cases {
            let store = try open(one.book), book = try await store.reportBook(), ids = try await ids(store)
            func accounts(_ key: String) -> [Guid] { (one.accounts[key] ?? []).compactMap { ids[$0] } }
            let tax = TaxOptions(sales: accounts("Sales"), purchases: accounts("Purchases"), taxes: accounts("Tax Accounts"))
            let options = tax.ledger
            let details = try await store.transactionDetails(in: options.accounts)
            await store.close()
            let lines = try book.ledger(from: one.from, to: one.to, options, details: details)
            func cells(_ line: LedgerLine) throws -> [String] { try line.columns.map { try $0.map { try $0.formatted(fraction: 100) } ?? "" } }
            let mine = try lines.filter { $0.kind == .entry }.map { [$0.description] + (try cells($0)) }.sorted { $0.joined() < $1.joined() }
            let text = one.rows.map { $0.map { cell -> String in if case .text(let text) = cell { text.replacing("$", with: "").replacing(",", with: "") } else { "" } } }
            let right = text.dropFirst().dropLast().map { [$0[2]] + $0.dropFirst(4) }.sorted { $0.joined() < $1.joined() }
            #expect(mine == right, "\(one.accounts)")
            let total = try #require(lines.last { $0.kind == .grandTotal })
            #expect(try cells(total) == Array(try #require(text.last).dropFirst(4)), "\(one.accounts)")
        }
    }

    @Test("the forecast counts each currency at the price nearest to each day")
    func forecast() async throws {
        let cases = try cases("Balance Forecast")
        #expect(cases.count == 6)
        for one in cases {
            let store = try open(one.book), ids = try await ids(store)
            let points = try await store.forecast(of: Set((one.accounts["Accounts"] ?? []).compactMap { ids[$0] }), from: one.from, to: one.to, .month)
            await store.close()
            func row(_ name: String, _ amount: (ForecastPoint) -> Money) throws -> [ChartReportTests.Cell] {
                [.text(name)] + (try points.map { .number(try #require(Double(amount($0).formatted(fraction: 100)))) })
            }
            let mine = [[.text("Date")] + points.map { .text($0.day) }, try row("Minimum", \.lowest), try row("Balance", \.balance)]
            #expect(mine == one.rows, "\(one.accounts)")
        }
    }

    @Test("a plan between two currencies moves both, at the nearest price")
    func mixed() async throws {
        let store = try open("currency-schedule-desktop"), ids = try await ids(store)
        let euros = try #require(ids["Euro bank"]), bank = try #require(ids["Bank"]), paris = try #require(ids["Paris"])
        let plans = try await store.scheduledTransactions()
        #expect(plans.map(\.currency).sorted() == ["EUR", "USD"])
        #expect(plans.allSatisfy { $0.canEnter && !$0.isPlain })
        let changes = try await store.plannedChanges(from: "2026-06-01", to: "2026-06-30"), book = try await store.reportBook()
        #expect(try changes[paris] == Money(num: 50, denom: 1))
        #expect(try changes[bank] == Money(num: -110, denom: 1))
        // 110 dollars on June 20 at 1.2025 are 91.48 euros, less the rent of 50.
        #expect(try changes[euros] == Money(num: 41_48, denom: 100).normalized())
        let lines = try book.plannedSummary(changes, on: "2026-06-30")
        await store.close()
        // 41.48 euros and the 110 dollars.
        #expect(lines.contains { $0.kind == .account(euros) && $0.amounts.contains(try? Money(num: 49_88, denom: 100).normalized()) })
        #expect(book.held(changes)[euros]?.unit == "EUR")
    }

    @Test("entered, a plan is in its own currency, as GnuCash enters it")
    func entered() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plans-\(UUID().uuidString).gnucash")
        defer { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.copyItem(at: Self.root.appendingPathComponent("Fixtures/books/currency-schedule-desktop.gnucash"), to: url)
        let store = try BookStore(url: url), ids = try await ids(store), system = SystemIDGenerator()
        let plans = try await store.scheduledTransactions()
        let rent = try #require(plans.first { $0.name == "Paris rent" }), saving = try #require(plans.first { $0.name == "Euros each month" })
        let one = try await store.approveScheduledInstance(rent.guid, date: "2026-02-15", ids: system)
        let other = try await store.approveScheduledInstance(saving.guid, date: "2026-05-20", ids: system)
        #expect(try await store.currency(of: one) == "EUR")
        #expect(try await store.currency(of: other) == "USD")
        let all = try await store.transactions()
        func side(_ id: Guid, _ name: String) throws -> StoredSplit { try #require(all.first { $0.guid == id }?.splits.first { $0.accountGuid == ids[name] }) }
        #expect(try side(one, "Euro bank").quantity?.normalized() == Money(num: -50, denom: 1))
        #expect(try side(other, "Bank").value.normalized() == Money(num: -110, denom: 1))
        #expect(try side(other, "Euro bank").value.normalized() == Money(num: 110, denom: 1))
        #expect(try side(other, "Euro bank").quantity?.normalized() == Money(num: 91_48, denom: 100).normalized())

        for price in try await store.prices() { try await store.deletePrice(price.guid) }
        await #expect(throws: ScheduledTransactionError.noPrice(of: "USD", in: "EUR")) {
            try await store.approveScheduledInstance(saving.guid, date: "2026-06-20", ids: system)
        }
        try await store.approveScheduledInstance(rent.guid, date: "2026-03-15", ids: system)
        await store.close()
    }
}
