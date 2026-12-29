// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew of books in several currencies, from scripts/currency-rest-answers.py.
@Suite("The journal, the breakdown and budgets in other currencies")
struct CurrencyRestTests {
    private struct Case: Decodable {
        let report: String, account: String, from: String, to: String
        let rows: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func cases(_ report: String) throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/currency-rest.json"))).filter { $0.report == report }
    }

    private func open(_ name: String) throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(name).gnucash")) }

    /// Digits alone, with as many decimals as there are: "10. ACME" and "10.0000" are both "10".
    private func plain(_ text: String) -> String {
        // Nothing planned is a dot, and the sign of a dinar has one.
        if text == "." { return "0" }
        var text = text.replacing("\u{62F}.\u{643}", with: "").replacing(",", with: "").filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }
        while text.contains("."), text.last == "0" || text.last == "." { text.removeLast() }
        return text
    }

    private func plain(_ money: Money?) throws -> String { try money.map { plain(try $0.formatted(fraction: 10_000)) } ?? "" }

    private func american(_ day: String) -> String { "\(day.dropFirst(5).prefix(2))/\(day.suffix(2))/\(day.dropFirst(2).prefix(2))" }

    @Test("the journal has each side in its own currency, and totals for each")
    func journal() async throws {
        let store = try open("currency-desktop"), book = try await store.reportBook(), paths = book.paths(separator: ".")
        await store.close()
        let cases = try cases("General Journal")
        #expect(cases.count == 1)
        for one in cases {
            let lines = try book.journal(from: one.from, to: one.to, details: [:])
            // On one day GnuCash goes by when an entry was made, which is not asked for here.
            let right = one.rows.dropFirst().filter { !$0[0].hasPrefix("Total") }.map { [$0[0], $0[1], $0[2], plain($0[3]), plain($0[4])] }
            let mine = try lines.filter { $0.kind != .grandTotal }.map { line -> [String] in
                let amount = try line.amount.map { try plain($0.num < 0 ? $0.negated() : $0) } ?? "", isIn = (line.amount?.num ?? 0) > 0
                return [line.kind == .entry ? american(line.day) : "", line.kind == .entry ? line.description : "", line.account.flatMap { paths[$0] } ?? "", isIn ? amount : "", isIn ? "" : amount]
            }
            #expect(mine == right)
            // The dinars, the shares and all others have sums of their own.
            let sums = lines.filter { $0.kind == .grandTotal }
            let debits = Set(one.rows.filter { $0[0] == "Total Debits" }.map { plain($0[1]) }), credits = Set(one.rows.filter { $0[0] == "Total Credits" }.map { plain($0[1]) })
            #expect(try Set(sums.compactMap(\.moneyIn).filter { $0.num != 0 }.map(plain)) == debits)
            #expect(try Set(sums.compactMap(\.moneyOut).filter { $0.num != 0 }.map(plain)) == credits)
            #expect(sums.first?.unit == nil && sums.last?.isShares == true)
        }
    }

    @Test("the breakdown has each column in the unit of its account")
    func breakdown() async throws {
        let store = try open("currency-desktop"), book = try await store.reportBook(), names = book.names()
        await store.close()
        let cases = try cases("Transaction Breakdown Report")
        #expect(cases.count == 10)
        for one in cases {
            let account = try #require(names.first { $0.value == one.account }?.key)
            let found = try book.breakdown(of: account, from: one.from, to: one.to, mostColumns: 50)
            let body = one.rows.filter { $0[0].contains("/") && !$0[0].hasPrefix("Total") }, total = try #require(one.rows.last)
            #expect(try found.rows.map { [american($0.day), $0.description] + (try $0.amounts.map(plain)) } == body.map { [$0[0], $0[2]] + $0.dropFirst(3).map(plain) }, "\(one.account)")
            #expect(try found.totals.map(plain) == total.dropFirst(3).map(plain), "\(one.account)")
            #expect(found.units.count == found.accounts.count)
        }
    }

    @Test("a plan in euros is worth what it was when its time began, and an expense what it was at the end")
    func budget() async throws {
        let store = try open("currency-budget-desktop"), budget = try #require(try await store.budgets().first)
        let book = try await store.budgetBook(budget.guid), names = book.book.names()
        await store.close()
        var options = BudgetReportOptions()
        (options.accounts, options.levels) = (Set(names.filter { $0.value == "Expenses" || $0.value == "Income" }.map(\.key)), 1)
        let table = try book.table(options), rows = try #require(try cases("Budget Report").first).rows
        for name in ["Income", "Expenses"] {
            let right = try #require(rows.first { $0[0] == name }).dropFirst(2).map(plain), mine = try #require(table.rows.first { $0.name == name })
            #expect(try mine.cells.flatMap { [try plain($0.budget), try plain($0.actual)] } == right.map { $0 }, "\(name)")
        }
        let paris = try #require(names.first { $0.value == "Paris" }?.key), plan = try #require(try book.planned(of: paris, 0...0))
        #expect(plan.unit == "EUR")
        #expect(try plain(plan.amount) == "400")
    }

    @Test("a sale in euros is taxed at the price nearest to its day")
    func taxes() async throws {
        let store = try open("currency-desktop"), book = try await store.reportBook(), names = book.names()
        await store.close()
        let sales = try #require(names.first { $0.value == "Euro sales" }?.key)
        let filer = TaxFiler(name: "", kind: TaxFiler.person)
        let schedule = try book.taxSchedule([sales: TaxMark(code: String(TaxLine.reportOnly))], for: filer, from: "2026-01-01", to: "2026-12-31")
        // 850.50 on April 1, at the $1.15 of March 31.
        #expect(try schedule.lines.map { try plain($0.total) } == ["978.08"])
    }
}
