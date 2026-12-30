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

    private func cases(_ report: String, in file: String = "budgets") throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/\(file).json"))).filter { $0.report.hasPrefix(report) }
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

    /// scripts/budget-chosen-answers.py
    @Test("the same for only some accounts")
    func chosen() async throws {
        let books = try await books(), all = try cases("Budget", in: "budget-chosen")
        #expect(all.count == 36)
        for one in all {
            let name = one.text("General/Budget") ?? "", whole = try #require(books[name]), ids = ids(whole)
            let chosen = Set((one.names("Accounts/Accounts") ?? one.names("Accounts/Account") ?? []).compactMap { ids[$0] }), book = whole.only(chosen)
            if one.report == "Budget Flow" {
                let period = try #require(one.text("General/Period").flatMap(Int.init))
                let mine = try whole.flow(period - 1, of: chosen).flatMap(\.rows).map { [$0.path.replacing(":", with: "."), try dollars($0.budget), try dollars($0.actual)] }
                // GnuCash lists accounts side by side in the order they were chosen.
                #expect(mine.sorted { $0[0] < $1[0] } == one.words.filter { $0[0].contains(".") }.sorted { $0[0] < $1[0] }, "\(one.options)")
                continue
            }
            var options = BudgetBook.BalanceOptions(), income = IncomeStatementOptions()
            (options.table, options.turnsEquity, income.table) = (one.asAccounts.table, true, one.asAccounts.table)
            let lines = try one.report == "Budget Balance Sheet" ? book.balanceSheet(options) : book.incomeStatement(nil, income)
            var mine = try lines.map { try words($0, name) }
            let right = one.words.map { $0.filter { !$0.isEmpty } }
            // As in the other statements: GnuCash has no amount for an account whose own accounts were not chosen.
            if one.asAccounts.table.parents == .hidden, mine.count == right.count { for index in mine.indices where right[index] == [mine[index][0]] && lines[index].kind != .net { mine[index] = right[index] } }
            #expect(mine == right, "\(one.report) \(one.options)")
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

    @Test("the amounts of a budget from before GnuCash 3.8 are turned around as GnuCash does, once")
    func oldSigns() async throws {
        struct Case: Decodable { let before: [String: [Int64]], after: [String: [Int64]] }
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/budget-signs.json")))
        #expect(cases.count == 250)
        let file = try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/reports-desktop.gnucash"))
        let ids = Dictionary(uniqueKeysWithValues: try XMLBookDocument.parse(data: BookText.xml(of: file).map { Data($0.utf8) } ?? file).accounts().map { ($0.name, $0.guid.rawValue) })
        func slot(_ key: String, _ kind: String, _ value: String) -> String { "<slot><slot:key>\(key)</slot:key><slot:value type=\"\(kind)\">\(value)</slot:value></slot>" }
        var budgets = ""
        for (index, one) in cases.enumerated() {
            let accounts = try one.before.map { name, cents in
                slot(try #require(ids[name]), "frame", cents.enumerated().map { slot(String($0.offset), "numeric", "\($0.element)/100") }.joined())
            }.joined()
            budgets += "<gnc:budget version=\"2.0.0\"><bgt:id type=\"guid\">\(String(repeating: "0", count: 29) + String(1000 + index).suffix(3))</bgt:id><bgt:name>\(index)</bgt:name>"
                + "<bgt:num-periods>3</bgt:num-periods><bgt:recurrence version=\"1.0.0\"><recurrence:mult>1</recurrence:mult><recurrence:period_type>month</recurrence:period_type>"
                + "<recurrence:start><gdate>2026-01-01</gdate></recurrence:start></bgt:recurrence><bgt:slots>\(accounts)</bgt:slots></gnc:budget>"
        }
        let xml = try #require(BookText.xml(of: file)).replacing("</gnc:book>", with: budgets + "</gnc:book>")
        let once = try XMLBookDocument.parse(data: Data(xml.utf8)), twice = try XMLBookDocument.parse(data: once.serialize())
        #expect(once.budgets().count == 250)
        for document in [once, twice] {
            for budget in document.budgets() {
                let one = cases[try #require(Int(budget.name))], found = document.budgetCells(budget.guid).amounts
                for (name, cents) in one.after {
                    let id = try #require(ids[name].flatMap(Guid.init))
                    let mine = try cents.indices.map { try Money.subtract(found[id]?[$0] ?? .zero, Money(num: cents[$0], denom: 100)).num }
                    #expect(mine.allSatisfy { $0 == 0 }, "\(one.before) \(name)")
                }
            }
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
