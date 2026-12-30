// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew with options that the other tests leave alone, from scripts/more-options-answers.py.
@Suite("Options of reports, one by one")
struct MoreOptionsTests {
    private struct Case: Decodable {
        enum Value: Decodable, Equatable {
            case text(String), yes(Bool), names([String])

            init(from decoder: any Decoder) throws {
                let one = try decoder.singleValueContainer()
                self = if let text = try? one.decode(String.self) { .text(text) } else if let flag = try? one.decode(Bool.self) { .yes(flag) } else { .names(try one.decode([String].self)) }
            }
        }

        let report: String
        let options: [String: Value]
        /// Without the empty cells.
        let rows: [[String]]

        func text(_ key: String) -> String { if case .text(let text) = options[key] { text } else { "" } }
        func names(_ key: String) -> [String]? { if case .names(let names) = options[key], !names.isEmpty { names } else { nil } }
        func row(_ name: String) -> [String]? { rows.first { $0.first == name } }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func cases(_ report: String) throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/more-options.json"))).filter { $0.report == report }
    }

    private func open(_ name: String) throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(name)-desktop.gnucash")) }

    private func source(_ one: Case, _ key: String) throws -> PriceSource {
        try #require(["pricedb-latest": PriceSource.latest, "pricedb-nearest": .nearest, "pricedb-before": .before, "average-cost": .averageCost, "weighted-average": .weighted][one.text(key)])
    }

    /// "-$1,234.50" is -123450.
    private func cents(_ text: String?) -> Int? { text.flatMap { Int($0.filter { $0.isNumber || $0 == "-" }) } }
    private func cents(_ money: Money?) throws -> Int? { try money.flatMap { Int(try $0.formatted(fraction: 100).filter { $0 != "." }) } }

    @Test("the flow of a budget at the prices that were chosen")
    func flow() async throws {
        let store = try open("currency-budget"), budget = try #require(try await store.budgets().first), book = try await store.budgetBook(budget.guid)
        await store.close()
        let names: [ReportPart: String] = [.assets: "Assets", .liabilities: "Liabilities", .equity: "Equities", .income: "Income", .expenses: "Expenses"]
        let all = try cases("Budget Flow")
        #expect(all.count == 20)
        for one in all {
            let period = try #require(Int(one.text("General/Period"))) - 1, source = try source(one, "General/Price Source")
            // GnuCash takes the last day of the period after this one.
            let last = period + 1 < book.periods.count ? book.periods[period + 1].to : "2027-03-31"
            for (part, rows) in try book.priced(on: last, source).flow(period) {
                let right = try #require(one.rows.last { $0.first == names[part] })
                let mine = [try rows.map(\.budget).reduce(.zero, Money.add), try rows.map(\.actual).reduce(.zero, Money.add)]
                #expect(try mine.map { try cents($0) } == [cents(right[1]), cents(right[2])], "\(part) \(one.options)")
            }
        }
    }

    @Test("a planned statement at the prices of its first day, and these below it")
    func plans() async throws {
        let store = try open("currency-budget"), budget = try #require(try await store.budgets().first), book = try await store.budgetBook(budget.guid)
        await store.close()
        for one in try cases("Budget Income Statement") + cases("Budget Balance Sheet") {
            let first = Int(one.text("General/Range start")).map { $0 - 1 } ?? 0, last = Int(one.text("General/Range end")).map { $0 - 1 } ?? book.periods.count - 1
            let source = try source(one, "Commodities/Price Source"), day = book.eve(of: first), priced = try book.priced(on: day, source)
            func total(_ lines: [ReportLine], _ kind: ReportLine.Kind) throws -> Int? { try cents(lines.first { $0.kind == kind }?.amounts.first ?? nil) }
            if one.report == "Budget Balance Sheet" {
                let lines = try priced.balanceSheet()
                for (part, name) in [(ReportPart.assets, "Total Assets"), (.liabilities, "Total Liabilities"), (.equity, "Total Equity")] {
                    #expect(try total(lines, .total(part)) == cents(one.row(name)?.last), "\(name) \(one.options)")
                }
            } else {
                let lines = try priced.incomeStatement(first...last)
                let mine = [try total(lines, .total(.income)), try total(lines, .total(.expenses))], right = [cents(one.row("Total Revenue")?.last), cents(one.row("Total Expenses")?.last)]
                #expect(mine == right, "\(one.options)")
            }
            let told = try #require(one.row("\u{20AC}1.00")?.last), euro = try book.rates(on: day, source).first { $0.unit == "EUR" }?.worth
            // "$1 + 113/1520", or "$1.10".
            let parts = told.dropFirst().split(separator: " + "), rest = try parts.dropFirst().first.map { try $0.split(separator: "/").map { try #require(Double($0)) } }
            let right = try #require(Double(parts[0])) + (rest.map { $0[0] / $0[1] } ?? 0)
            #expect(abs(right - (euro.map { Double($0.num) / Double($0.denom) } ?? 0)) < 0.000_001, "\(one.options)")
        }
    }

    @Test("what customers brought in, counted with some accounts only")
    func customers() async throws {
        let store = try open("party"), names = try await store.reportBook().names(), all = try cases("Customer Summary")
        #expect(all.count > 5)
        func ids(_ chosen: [String]?) -> Set<Guid>? { chosen.map { chosen in Set(names.filter { chosen.contains($0.value) }.map(\.key)) } }
        for one in all {
            let summary = try await store.customerSummary(
                from: one.text("General/From"), to: one.text("General/To"), incomes: ids(one.names("Income Accounts/Income Accounts")), costs: ids(one.names("Expense Accounts/Expense Accounts")))
            func row(_ row: CustomerSummary.Row) throws -> [Int?] { [try cents(row.profit), row.markup ?? 0, try cents(row.sales), try cents(row.costs)] }
            for line in summary.rows { #expect(try row(line) == one.row(line.customer == nil ? "No Customer" : line.name)?.dropFirst().map { cents($0) }, "\(line.name) \(one.options)") }
            #expect(try row(summary.total) == one.rows.last?.dropFirst().map { cents($0) } && summary.rows.count == one.rows.count - 3, "\(one.options)")
        }
        await store.close()
    }

    @Test("a sale in euros on the tax return, at the price of its day or of the last day")
    func exchange() async throws {
        let store = try open("currency"), book = try await store.reportBook()
        await store.close()
        let sales = try #require(book.names().first { $0.value == "Euro sales" }?.key), all = try cases("Tax Schedule Report/TXF Export")
        #expect(all.count == 6)
        for one in all {
            var options = TaxScheduleOptions()
            options.countsAtEnd = one.text("Display/Currency conversion date") == "conv-to-report-date"
            let schedule = try book.taxSchedule(
                [sales: TaxMark(code: "261")], for: TaxFiler(name: "", kind: TaxFiler.person), from: one.text("General/From"), to: one.text("General/To"), options)
            #expect(try schedule.lines.filter { $0.total.num != 0 }.map { try cents($0.total) } == [cents(one.rows.last?.last)], "\(one.options)")
        }
    }

    @Test("fees that are marked with another word")
    func fees() async throws {
        let store = try open("average"), names = try await store.reportBook().names(), all = try cases("IFRS weighted-average cost basis report")
        #expect(all.count == 6)
        for one in all {
            let account = try #require(names.first { $0.value == one.text("General/Stock Account") }?.key)
            let mine = try await store.averageCost(of: account, from: "2024-01-01", to: "2026-12-31", feeWord: one.text("General/Action field filter for fees"))
            #expect(mine.steps.count == one.rows.count - 1)
        }
        // The $10.00 of the first purchase are a part of the price then, and the cost is the same.
        let alder = try #require(names.first { $0.value == "Alder Mills" }?.key)
        let usual = try await store.averageCost(of: alder, from: "2024-01-01", to: "2024-02-28"), other = try await store.averageCost(of: alder, from: "2024-01-01", to: "2024-02-28", feeWord: "Fees")
        #expect(try usual.steps.map { [try cents($0.paid), try cents($0.fees), try cents($0.cost)] } == [[100_000, 1_000, 101_000]])
        #expect(try other.steps.map { [try cents($0.paid), try cents($0.fees), try cents($0.cost)] } == [[101_000, 0, 101_000]])
        await store.close()
    }
}
