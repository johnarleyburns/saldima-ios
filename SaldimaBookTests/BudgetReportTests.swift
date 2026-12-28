// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// What GnuCash 5.16 draws for the budgets of `budget-desktop.gnucash`, from scripts/budget-answers.py.
@Suite("Budget reports")
struct BudgetReportTests {
    private struct Case: Decodable {
        let report: String
        let options: [String: AccountReportTests.Choice]

        enum Rows: Decodable {
            case words([[String]]), pictures([[[ChartReportTests.Cell]]])
            init(from decoder: any Decoder) throws {
                let one = try decoder.singleValueContainer()
                self = if let words = try? one.decode([[String]].self) { .words(words) } else { .pictures(try one.decode([[[ChartReportTests.Cell]]].self)) }
            }
        }

        let rows: Rows

        var words: [[String]] { if case .words(let words) = rows { words } else { [] } }
        var pictures: [[[ChartReportTests.Cell]]] { if case .pictures(let pictures) = rows { pictures } else { [] } }
        func text(_ key: String) -> String? { if case .text(let text) = options[key] { text } else { nil } }
        func flag(_ key: String, _ usual: Bool) -> Bool { if case .yes(let flag) = options[key] { flag } else { usual } }
        func names(_ key: String) -> [String]? { if case .names(let names) = options[key] { names } else { nil } }
        var asAccounts: AccountReportTests.Case { .init(report: report, options: options, rows: []) }

        /// Counted from 0.
        func range(_ first: String, _ last: String) -> ClosedRange<Int>? {
            guard let first = text(first).flatMap(Int.init), let last = text(last).flatMap(Int.init) else { return nil }
            return first - 1...last - 1
        }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func cases(_ report: String) throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/budgets.json"))).filter { $0.report.hasPrefix(report) }
    }

    private func books() async throws -> [String: BudgetBook] {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/budget-desktop.gnucash"))
        var found: [String: BudgetBook] = [:]
        for one in try await store.budgets() { found[one.name] = try await store.budgetBook(one.guid) }
        await store.close()
        return found
    }

    private func dollars(_ money: Money, dot: Bool = false) throws -> String {
        if dot, money.num == 0 { return "." }
        let text = try money.formatted(fraction: 100).replacing("-", with: ""), parts = text.split(separator: ".")
        var whole = String(parts[0]), groups: [String] = []
        while whole.count > 3 {
            groups.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(3)
        }
        return (money.num < 0 ? "-$" : "$") + ([whole] + groups).joined(separator: ",") + "." + parts[1]
    }

    private func ids(_ book: BudgetBook) -> [String: Guid] {
        Dictionary(uniqueKeysWithValues: book.book.paths().map { ($1.split(separator: ":").last.map(String.init) ?? "", $0) })
    }

    @Test("what was planned and what happened, for any periods and accounts")
    func table() async throws {
        let books = try await books(), all = try cases("Budget Report")
        #expect(all.count > 100)
        for one in all {
            let book = try #require(books[one.text("General/Budget") ?? ""]), ids = ids(book)
            var options = BudgetReportOptions()
            options.levels = Int(one.text("Accounts/Account Display Depth") ?? "2")
            options.isFlat = one.flag("Accounts/Flatten list to depth limit", false)
            options.accounts = one.names("Accounts/Account").map { Set($0.compactMap { ids[$0] }) }
            options.includesChildren = one.flag("Accounts/Always show sub-accounts", false)
            options.showsUnused = one.flag("Display/Include accounts with zero total balances and budget values", true)
            options.addsUp = one.flag("General/Use accumulated amounts", false)
            options.hasBefore = one.flag("General/Include collapsed periods before selected.", true)
            options.hasAfter = one.flag("General/Include collapsed periods after selected.", true)
            options.looksOnlyAtChosen = true
            options.hasTotal = one.flag("Display/Show Column with Totals", false)
            options.range = one.range("General/Exact start period", "General/Exact end period")
            let (hasBudget, hasActual, hasDifference) = (one.flag("Display/Show Budget", true), one.flag("Display/Show Actual", true), one.flag("Display/Show Difference", false))
            let table = try book.table(options)
            let mine = try table.rows.map { row in
                [row.name] + (try row.cells.flatMap { cell in
                    let difference = try cell.difference
                    return (hasBudget ? [try dollars(cell.budget, dot: true)] : []) + (hasActual ? [try dollars(cell.actual)] : [])
                        + (hasDifference ? [try dollars(difference, dot: cell.budget.num == 0)] : [])
                })
            }
            // Below the days and the names of the columns.
            let right = one.words.drop { $0[0].isEmpty }.map { $0.filter { !$0.isEmpty } }
            #expect(mine == right, "\(one.options)")
        }
    }

    /// The name and the amount of each line. A loss is said in words.
    private func words(_ line: ReportLine, _ period: String) throws -> [String] {
        let names: [ReportPart: String] = [.assets: "Assets", .liabilities: "Liabilities", .equity: "Equity", .income: "Revenue", .expenses: "Expenses"]
        let new: [ReportPart: String] = [.assets: "Allocated Assets", .liabilities: "New Liabilities", .equity: "New Equity"]
        let amount = try line.amounts.first?.map { try dollars($0) }, isLoss = amount?.hasPrefix("-") == true, size = amount.map { $0.replacing("-", with: "") }
        let (text, told): (String, String?) = switch line.kind {
        case .heading(.income): ("Revenues", amount)
        case .heading(let part): (names[part] ?? "", amount)
        case .account: (line.name, amount)
        case .subtotal: ("Total " + line.name, amount)
        case .total(let part): ("Total " + (names[part] ?? ""), amount)
        case .before(let part): ("Existing " + (names[part] ?? ""), amount)
        case .planned(let part): (new[part] ?? "", amount)
        case .earningsBefore: (isLoss ? "Existing Retained Losses" : "Existing Retained Earnings", size)
        case .earningsPlanned: (isLoss ? "New Retained Losses" : "New Retained Earnings", size)
        case .unplaced: ("Unallocated Assets", amount)
        case .liabilitiesAndEquity: ("Total Liabilities & Equity", amount)
        case .net: ((isLoss ? "Net loss for Budget " : "Net income for Budget ") + period, size)
        default: ("?", amount)
        }
        return [text] + (told.map { [$0] } ?? [])
    }

    @Test("the income statement and the balance sheet if all goes as planned", arguments: ["Budget Income Statement", "Budget Profit & Loss", "Budget Balance Sheet"])
    func statements(report: String) async throws {
        let books = try await books()
        for one in try cases(report) {
            let name = one.text("General/Budget") ?? "", book = try #require(books[name])
            let lines: [ReportLine], range = one.range("General/Range start", "General/Range end")
            if report == "Budget Balance Sheet" {
                var options = BudgetBook.BalanceOptions()
                (options.table, options.tellsNew, options.turnsEquity) = (one.asAccounts.table, one.flag("Display/Include new/existing totals", true), true)
                lines = try book.balanceSheet(options)
            } else {
                var options = IncomeStatementOptions()
                (options.table, options.hasIncomeFirst) = (one.asAccounts.table, one.flag("Display/Display in standard, income first, order", true))
                lines = try book.incomeStatement(range, options)
            }
            let period = name + (range.map { $0.count == 1 ? " Period \($0.lowerBound + 1)" : " Periods \($0.lowerBound + 1) - \($0.upperBound + 1)" } ?? "")
            let mine = try lines.map { try words($0, period) }
            #expect(mine == one.words.map { $0.filter { !$0.isEmpty } }, "\(one.options)")
        }
    }

    @Test("both sides of the planned balance sheet agree, also with capital that is planned")
    func agrees() async throws {
        for book in try await books().values {
            let lines = try book.balanceSheet()
            #expect(lines.first { $0.kind == .total(.assets) }?.amounts == lines.last?.amounts)
        }
    }

    @Test("one period of each account, and an account over time")
    func flowAndChart() async throws {
        let books = try await books()
        for one in try cases("Budget Flow") {
            let book = try #require(books[one.text("General/Budget") ?? ""]), period = try #require(one.text("General/Period").flatMap(Int.init))
            let mine = try book.flow(period - 1).flatMap(\.rows).map { [$0.path.replacing(":", with: "."), try dollars($0.budget), try dollars($0.actual)] }
            #expect(mine == one.words.filter { $0[0].contains(".") }, "\(one.options)")
        }
        for one in try cases("Budget Chart") where !one.pictures.isEmpty {
            let book = try #require(books[one.text("General/Budget") ?? ""]), name = try #require(one.names("Accounts/Accounts")?.first)
            let account = try #require(ids(book)[name]), range = try #require(one.range("General/Exact start period", "General/Exact end period"))
            let cells = try book.line(of: account, range, addsUp: one.flag("Display/Running Sum", true))
            // GnuCash leaves the signs of the book here.
            let sign = book.book.parts[account]?.isCreditNormal == true ? -1.0 : 1.0
            func numbers(_ amount: (BudgetTable.Cell) -> Money) throws -> [ChartReportTests.Cell] {
                try cells.map { .number(try #require(Double(amount($0).formatted(fraction: 100))) * sign + 0) }
            }
            let mine = [try numbers(\.actual), try numbers(\.budget)], right = Array(one.pictures[0].dropFirst())
            #expect(one.pictures.count == 1 && right == mine, "\(one.options)")
        }
    }

    @Test("a budget that the app makes says that its amounts have the signs of their accounts, and notes are read")
    func signs() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("budget-\(UUID().uuidString).gnucash")
        defer { try? FileManager.default.removeItem(at: url) }
        try BookWriter.create(at: url, template: BookTemplates.personal, ids: SeededIDGenerator())
        let store = try BookStore(url: url)
        for name in ["One", "Two"] {
            _ = try await store.createBudget(.init(name: name, periodCount: 12, recurrence: Recurrence(periodType: .month, start: "2027-01-01")), ids: SeededIDGenerator(start: name == "One" ? 700 : 800))
        }
        let file = try Data(contentsOf: url), text = try #require(BookText.xml(of: file))
        #expect(text.components(separatedBy: "Use natural signs in budget amounts").count == 2)
        let notes = try #require(try await books()["Year 2026"]?.notes.values.flatMap(\.values).sorted())
        #expect(notes == ["A long drive", "Holidays & gifts", "Same as last year"])
    }
}
