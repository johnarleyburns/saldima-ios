// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Every line that GnuCash 5.16 drew side by side for `reports-desktop.gnucash`, from scripts/column-answers.py.
@Suite("Statements side by side")
struct ColumnReportTests {
    private enum Choice: Decodable {
        case yes(Bool), text(String)

        init(from decoder: any Decoder) throws {
            let one = try decoder.singleValueContainer()
            self = if let flag = try? one.decode(Bool.self) { .yes(flag) } else { .text(try one.decode(String.self)) }
        }

        var text: String { switch self { case .yes(let flag): String(flag); case .text(let text): text } }
    }

    private enum Cell: Decodable {
        case depth(Int), text(String)

        init(from decoder: any Decoder) throws {
            let one = try decoder.singleValueContainer()
            self = if let depth = try? one.decode(Int.self) { .depth(depth) } else { .text(try one.decode(String.self)) }
        }

        var text: String { switch self { case .depth(let depth): String(depth); case .text(let text): text } }
    }

    private struct Case: Decodable {
        let report: String
        let options: [String: Choice]
        let days: [String]
        let rows: [[Cell]]

        var said: String { options.map { "\($0.key): \($0.value.text)" }.sorted().joined(separator: ", ") }

        func text(_ key: String) -> String? { if case .text(let text) = options[key] { text } else { nil } }
        func flag(_ key: String, _ usual: Bool) -> Bool { if case .yes(let flag) = options[key] { flag } else { usual } }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func dollars(_ money: Money?) throws -> String {
        guard let money else { return "" }
        let text = try money.formatted(fraction: 100), isNegative = text.hasPrefix("-"), parts = (isNegative ? text.dropFirst() : text[...]).split(separator: ".")
        var whole = String(parts[0]), groups: [String] = []
        while whole.count > 3 {
            groups.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(3)
        }
        return (isNegative ? "-$" : "$") + ([whole] + groups).joined(separator: ",") + "." + parts[1]
    }

    private func words(_ line: ReportLine) -> String {
        let names: [ReportPart: String] = [.assets: "Asset", .liabilities: "Liability", .equity: "Equity", .income: "Income", .expenses: "Expense"]
        return switch line.kind {
        case .heading(let part): names[part] ?? ""
        case .account: line.name
        case .subtotal: "Total For " + line.name
        case .total(let part): "Total For " + (names[part] ?? "")
        case .earnings: "Retained Earnings"
        case .gains: "Unrealized Gains"
        case .liabilitiesAndEquity: "Total For Liability and Equity"
        case .net: "Total For Net Income"
        default: "?"
        }
    }

    private func american(_ day: String) -> String { "\(day.dropFirst(5).prefix(2))/\(day.suffix(2))/\(day.dropFirst(2).prefix(2))" }

    @Test("each line and each column is what GnuCash draws, with every option", arguments: ["Income Statement (Multicolumn)", "Balance Sheet (Multicolumn)"])
    func columns(report: String) async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/reports-desktop.gnucash"))
        let book = try await store.reportBook()
        await store.close()
        let all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/columns.json")))
        let cases = all.filter { $0.report == report }
        #expect(cases.count >= 100)
        let steps: [String: ChartOptions.Step] = [
            "YearDelta": .year, "HalfYearDelta": .halfYear, "QuarterDelta": .quarter, "MonthDelta": .month, "TwoWeekDelta": .twoWeeks, "WeekDelta": .week,
        ]
        for one in cases {
            var options = ColumnOptions()
            options.levels = one.text("Accounts/Levels of Subaccounts").flatMap(Int.init)
            options.addsUp = one.flag("Display/Parent account amounts include children", true)
            options.showsUnused = one.flag("Display/Include accounts with zero total balances", true)
            options.blanksZeros = one.flag("Display/Omit zero balance figures", false)
            if !one.flag("Display/Label sections", true) { options.headings = [] }
            if !one.flag("Display/Include totals", true) { options.totals = [] }
            options.isNewestFirst = one.flag("General/Period order is most recent first", true)
            options.hasWhole = one.flag("General/If more than 1 period column, include overall period?", false)
            let from = try #require(one.text("General/Start Date")), to = try #require(one.text("General/End Date"))
            let step = try #require(steps[one.text("General/Period duration") ?? ""]), isIncome = report.hasPrefix("Income")
            let table = try isIncome ? book.incomeStatements(from: from, to: to, every: step, closing: nil, options) : book.balanceSheets(from: from, to: to, every: step, options)
            let days = table.columns.map { isIncome ? "\(american($0.from)) to \(american($0.to))" : american($0.to) }
            #expect(days == one.days, "\(one.said)")
            let mine = try table.lines.map { line in try [String(line.depth), words(line)] + line.amounts.map(dollars) }
            // A title above a single line says nothing.
            let right = one.rows.map { $0.map(\.text) }.filter { $0[1] != "Net Income" }
            #expect(mine.count == right.count, "\(one.said)")
            if let index = mine.indices.first(where: { $0 >= right.count || mine[$0] != right[$0] }) {
                Issue.record("\(mine[index].prefix(6)) should be \(right.dropFirst(index).first?.prefix(6) ?? []): \(one.said)")
            }
        }
    }

    @Test("each column counts other currencies and shares at its own day, by each source of prices", arguments: ["Income Statement (Multicolumn)", "Balance Sheet (Multicolumn)"])
    func currencies(report: String) async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash"))
        let whole = try await store.reportBook(), accounts = try await store.accounts()
        await store.close()
        let all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/currency-columns.json")))
        let cases = all.filter { $0.report == report }, isIncome = report.hasPrefix("Income"), left = isIncome ? ["Pounds bought"] : ["Pounds bought", "Lunch in Paris"]
        let book = ReportBook(
            accounts: accounts, transactions: whole.transactions.filter { !left.contains($0.description) }, foreign: whole.foreign, closing: [], units: whole.units)
        #expect(cases.count == 35)
        let steps: [String: ChartOptions.Step] = ["HalfYearDelta": .halfYear, "QuarterDelta": .quarter, "MonthDelta": .month]
        let sources: [String: PriceSource] = [
            "pricedb-nearest": .nearest, "pricedb-before": .before, "pricedb-latest": .latest, "average-cost": .averageCost, "weighted-average": .weighted,
        ]
        for one in cases {
            var options = ColumnOptions()
            options.levels = one.text("Accounts/Levels of Subaccounts").flatMap(Int.init)
            options.addsUp = one.flag("Display/Parent account amounts include children", true)
            options.showsUnused = one.flag("Display/Include accounts with zero total balances", true)
            options.blanksZeros = one.flag("Display/Omit zero balance figures", false)
            options.isNewestFirst = one.flag("General/Period order is most recent first", true)
            options.prices = try #require(sources[one.text("Commodities/Price Source") ?? ""])
            let from = try #require(one.text("General/Start Date")), to = try #require(one.text("General/End Date"))
            let step = try #require(steps[one.text("General/Period duration") ?? ""])
            let table = try isIncome ? book.incomeStatements(from: from, to: to, every: step, closing: nil, options) : book.balanceSheets(from: from, to: to, every: step, options)
            // Its empty pounds are pounds.
            func plain(_ row: [String]) -> [String] { row[1] == "Pounds" ? [row[0], row[1]] : row.map { $0.hasPrefix("$0.00") ? "" : $0.replacing("\u{A3}0.00", with: "") } }
            let mine = try table.lines.map { line in plain(try [String(line.depth), words(line)] + line.amounts.map(dollars)) }
            let right = one.rows.map { plain($0.map(\.text)) }.filter { $0[1] != "Net Income" && !($0[1] == "Unrealized Gains" && $0.dropFirst(2).allSatisfy(\.isEmpty)) }
            // The app says the profit first and then the gains.
            func sorted(_ rows: [[String]]) -> [[String]] { rows.sorted { $0.joined(separator: "|") < $1.joined(separator: "|") } }
            let (ours, theirs) = (sorted(mine), sorted(right))
            for (one, two) in zip(ours, theirs) where one != two { Issue.record("\(one) should be \(two)") }
            #expect(ours.count == theirs.count, "\(one.said)")
        }
    }

    /// scripts/each-currency-answers.py
    @Test("each currency by itself, and shares by their number")
    func eachUnit() async throws {
        struct Case: Decodable {
            struct Row: Decodable { let depth: Int, name: String, amounts: [[String]] }
            let report: String, options: [String: Choice], rows: [Row]
        }
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash")), book = try await store.reportBook()
        await store.close()
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/each-currency.json")))
        #expect(cases.count == 28)
        let steps: [String: ChartOptions.Step] = ["HalfYearDelta": .halfYear, "QuarterDelta": .quarter, "MonthDelta": .month]
        for one in cases {
            func text(_ key: String) -> String? { if case .text(let text) = one.options[key] { text } else { nil } }
            func flag(_ key: String) -> Bool { if case .yes(let flag) = one.options[key] { flag } else { true } }
            var options = ColumnOptions()
            options.levels = text("Accounts/Levels of Subaccounts").flatMap(Int.init)
            (options.addsUp, options.showsUnused) = (flag("Display/Parent account amounts include children"), flag("Display/Include accounts with zero total balances"))
            options.isNewestFirst = flag("General/Period order is most recent first")
            let from = try #require(text("General/Start Date")), to = try #require(text("General/End Date")), step = try #require(steps[text("General/Period duration") ?? ""])
            let table = try book.eachUnit(options) { book, options in
                try one.report.hasPrefix("Income") ? book.incomeStatements(from: from, to: to, every: step, closing: nil, options) : book.balanceSheets(from: from, to: to, every: step, options)
            }
            /// "17. ACME" is 17 ACME, and the signs of money are left as they are.
            func plain(_ text: String) -> String {
                let digits = text.replacing("\u{62F}.\u{643}", with: "").filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }, unit = text.filter(\.isLetter).suffix(4)
                return "\(Double(digits.hasSuffix(".") ? String(digits.dropLast()) : digits) ?? .nan) \(["ACME", "FUND"].contains(unit) ? String(unit) : text.contains("$") ? "USD" : text.contains("\u{20AC}") ? "EUR" : text.contains("\u{A3}") ? "GBP" : text.contains("\u{A5}") ? "JPY" : "KWD")"
            }
            let mine = try table.lines.map { line in
                [String(line.line.depth), words(line.line)] + (try line.amounts.map { try $0.filter { $0.amount.num != 0 }.map { "\(try #require(Double($0.amount.formatted(fraction: 10_000)))) \($0.unit ?? "USD")" }.sorted().joined(separator: ", ") })
            }
            let right = one.rows.filter { $0.name != "Net Income" }.map { row in
                [String(row.depth), row.name] + row.amounts.map { $0.map(plain).filter { !$0.hasPrefix("0.0 ") && !$0.hasPrefix("-0.0 ") }.sorted().joined(separator: ", ") }
            }
            #expect(mine.count == right.count, "\(one.report) \(one.options)")
            for (one, two) in zip(mine, right) where one != two { Issue.record("\(one) should be \(two)") }
        }
    }

    @Test("a finished year keeps its profit, although the entries that close it are in the book")
    func closed() async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/reports-desktop.gnucash"))
        let book = try await store.reportBook()
        await store.close()
        var options = ColumnOptions()
        options.isNewestFirst = false
        func net(_ closing: EntryPattern?) throws -> [Money?] {
            try book.incomeStatements(from: "2025-01-01", to: "2026-12-31", every: .year, closing: closing, options).lines.last?.amounts ?? []
        }
        #expect(try net(nil).map(dollars) == ["$0.00", "$790.98"])
        let kept = try net(.closing), alone = try book.incomeStatement(from: "2025-01-01", to: "2025-12-31").last?.amounts.first ?? nil
        #expect(try kept.map(dollars) == [dollars(alone), "$790.98"])
        #expect(alone?.num != 0)
    }
}
