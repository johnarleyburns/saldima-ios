// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Every line that GnuCash 5.5 drew for `reports-desktop.gnucash`, from scripts/report-answers.py.
@Suite("Reports of accounts")
struct AccountReportTests {
    enum Choice: Decodable, Hashable {
        case yes(Bool), text(String), names([String])

        init(from decoder: any Decoder) throws {
            let one = try decoder.singleValueContainer()
            self = if let flag = try? one.decode(Bool.self) { .yes(flag) } else if let names = try? one.decode([String].self) {
                .names(names)
            } else { .text(try one.decode(String.self)) }
        }
    }

    enum Cell: Decodable {
        case depth(Int), text(String)

        init(from decoder: any Decoder) throws {
            let one = try decoder.singleValueContainer()
            self = if let depth = try? one.decode(Int.self) { .depth(depth) } else { .text(try one.decode(String.self)) }
        }

        var text: String { switch self { case .depth(let depth): String(depth); case .text(let text): text } }
    }

    struct Case: Decodable {
        var book: String?
        let report: String
        let options: [String: Choice]
        let rows: [[Cell]]

        func text(_ key: String) -> String? { if case .text(let text) = options[key] { text } else { nil } }
        func flag(_ key: String, _ usual: Bool) -> Bool { if case .yes(let flag) = options[key] { flag } else { usual } }

        var table: AccountTableOptions {
            var table = AccountTableOptions()
            if let levels = text("Accounts/Levels of Subaccounts") { table.levels = Int(levels) }
            table.isFlat = flag("Accounts/Flatten list to depth limit", false)
            table.parents = switch text("Display/Parent account balances") {
            case "recursive-bal": .total
            case "omit-bal": .hidden
            default: .own
            }
            table.prices = switch text("Commodities/Price Source") {
            case "pricedb-before": .before
            case "pricedb-latest": .latest
            case "average-cost": .averageCost
            case "weighted-average": .weighted
            default: .nearest
            }
            table.hasSubtotals = text("Display/Parent account subtotals") == "t"
            table.showsUnused = flag("Display/Include accounts with zero total balances", true)
            table.blanksZeros = flag("Display/Omit zero balance figures", false)
            return table
        }

        func parts(_ words: (ReportPart) -> String?) -> Set<ReportPart> {
            Set(ReportPart.allCases.filter { part in words(part).map { flag("Display/\($0)", true) } ?? true })
        }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func book(_ name: String = "reports-desktop") async throws -> ReportBook {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(name).gnucash"))
        let book = try await store.reportBook()
        await store.close()
        return book
    }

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

    /// As GnuCash words it. It says a loss in words, and then without the minus.
    private func words(_ line: ReportLine) throws -> (text: String, amounts: [String]) {
        let amounts = try line.amounts.map(dollars), isLoss = amounts.first?.hasPrefix("-") == true
        let size = amounts.map { $0.replacing("-", with: "") }
        let names: [ReportPart: String] = [.assets: "Assets", .liabilities: "Liabilities", .equity: "Equity", .income: "Revenue", .expenses: "Expenses"]
        return switch line.kind {
        case .heading(.income): ("Revenues", amounts)
        case .heading(let part): (names[part] ?? "", amounts)
        case .account: (line.name, amounts)
        case .subtotal: ("Total " + line.name, amounts)
        case .total(let part): ("Total " + (names[part] ?? ""), amounts)
        case .earnings: (isLoss ? "Retained Losses" : "Retained Earnings", size)
        case .gains: (isLoss ? "Unrealized Losses" : "Unrealized Gains", size)
        case .liabilitiesAndEquity: ("Total Liabilities & Equity", amounts)
        case .net: (isLoss ? "Net loss for Period" : "Net income for Period", size)
        case .sums, .balanced: ("", amounts)
        case .capitalBefore: ("Capital, before", amounts)
        case .capitalAfter: ("Capital, after", amounts)
        case .investments: ("Investments for Period", amounts)
        case .withdrawals: ("Withdrawals for Period", amounts)
        case .growth: (isLoss ? "Decrease in capital" : "Increase in capital", size)
        case .moneyIn: ("Money into selected accounts comes from", amounts)
        case .totalIn: ("Money In", amounts)
        case .moneyOut: ("Money out of selected accounts goes to", amounts)
        case .totalOut: ("Money Out", amounts)
        case .difference: ("Difference", amounts)
        case .before, .planned, .earningsBefore, .earningsPlanned, .unplaced: ("Of a budget", amounts)
        }
    }

    private func answers() throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/reports.json")))
    }

    @Test("each line of each report is what GnuCash draws, with every option", arguments: ["Balance Sheet", "Income Statement", "Profit & Loss", "Account Summary"])
    func trees(report: String) async throws {
        let book = try await book(), cases = try answers().filter { $0.report == report }
        #expect(cases.count >= 4)
        for one in cases {
            let lines: [ReportLine]
            switch report {
            case "Balance Sheet":
                var options = BalanceSheetOptions()
                options.table = one.table
                options.hasEquityLast = one.flag("General/Use standard US layout", true)
                options.headings = one.parts { "Label the \($0.rawValue) section" }
                options.totals = one.parts { "Include \($0.rawValue) total" }
                lines = try book.balanceSheet(on: #require(one.text("General/Balance Sheet Date")), options)
            case "Account Summary": lines = try book.accountSummary(on: #require(one.text("General/Date")), one.table)
            default:
                var options = IncomeStatementOptions()
                options.table = one.table
                options.hasIncomeFirst = one.flag("Display/Display in standard, income first, order", true)
                let names = [ReportPart.income: "revenue", .expenses: "expense"]
                options.headings = one.parts { names[$0].map { "Label the \($0) section" } }
                options.totals = one.parts { names[$0].map { "Include \($0) total" } }
                lines = try book.incomeStatement(from: #require(one.text("General/Start Date")), to: #require(one.text("General/End Date")), options)
            }
            let mine = try lines.map { line in
                let words = try words(line)
                return [String(line.depth), words.text, words.amounts.first ?? ""]
            }
            let right = one.rows.map { $0.map(\.text) }.filter { $0[1] != "Account title" }
            #expect(mine == right, "\(report) \(one.options)")
        }
    }

    /// scripts/chosen-answers.py
    @Test("of only some accounts, a report says what GnuCash says")
    func chosen() async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/chosen.json")))
        #expect(cases.count == 108)
        let books = ["reports": try await book(), "currency": try await book("currency-desktop")]
        for one in cases {
            let whole = try #require(one.book.flatMap { books[$0] }), paths = whole.paths()
            guard case .names(let names) = one.options["Accounts/Accounts"] else { throw ReportError.badPattern }
            let book = whole.only(Set(paths.filter { names.contains($0.value.split(separator: ":").last.map(String.init) ?? "") }.keys)), lines: [ReportLine]
            switch one.report {
            case "Balance Sheet":
                var options = BalanceSheetOptions()
                options.table = one.table
                lines = try book.balanceSheet(on: #require(one.text("General/Balance Sheet Date")), options)
            case "Account Summary": lines = try book.accountSummary(on: #require(one.text("General/Date")), one.table)
            default:
                var options = IncomeStatementOptions()
                options.table = one.table
                lines = try book.incomeStatement(from: #require(one.text("General/Start Date")), to: #require(one.text("General/End Date")), options)
            }
            let mine = try lines.map { line in
                let words = try words(line)
                return [String(line.depth), words.text, words.amounts.first ?? ""]
            }
            var right = one.rows.map { $0.map(\.text) }.filter { !["Account title", "Balance"].contains($0[1]) && !($0[1].hasPrefix("Unrealized") && $0[2] == "$0.00") }
            // Without amounts for accounts that have others in them, GnuCash is silent about such an account also when none of the others was
            // chosen, though its total counts it. Here it has its amount.
            if one.table.parents == .hidden, mine.count == right.count {
                for index in right.indices where right[index][2].isEmpty && mine[index][0...1] == right[index][0...1] && (mine.count == index + 1 || mine[index + 1][0] <= mine[index][0]) { right[index] = mine[index] }
            }
            #expect(mine == right, "\(one.report) \(one.options)")
        }
    }

    /// The amounts are those that GnuCash 5.16 draws in "Balance Sheet (eguile)" with its usual options, where expenses are negative. It rounds
    /// the earnings to $4,425.77 (docs/UPSTREAM.md, 21).
    @Test("a balance sheet can say which income and expenses its earnings come from")
    func earnings() async throws {
        let book = try await BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash")).reportBook()
        var options = BalanceSheetOptions()
        (options.table.levels, options.table.prices, options.showsEarnings) = (nil, .averageCost, true)
        let lines = try book.balanceSheet(on: "2026-12-31", options), start = try #require(lines.firstIndex { $0.kind == .heading(.income) })
        let found = try lines[start...].prefix(11).map { line in
            let words = try words(line).text, amount = try line.amounts.first??.rounded(toFraction: 100).formatted(fraction: 100) ?? ""
            return "\(words) \(amount)"
        }
        #expect(found == [
            "Revenues ", "Income 0.00", "Euro sales 913.73", "Salary 4000.00", "Total Revenue 4913.73", "Expenses ", "Expenses 0.00", "Fees 7.00", "Food 88.10", "Paris 392.85",
            "Total Expenses 487.95",
        ])
        #expect(lines.dropFirst(start + 11).first?.kind == .earnings)
        options.showsEarnings = false
        #expect(try book.balanceSheet(on: "2026-12-31", options) == Array(lines[..<start]) + Array(lines[(start + 11)...]))
    }

    @Test("other currencies and shares are worth what GnuCash says, by each source of prices")
    func currencies() async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash"))
        let whole = try await store.reportBook()
        await store.close()
        // An expense in euros that was paid in dollars makes the two sides of GnuCash's balance sheet differ.
        let lunch = try #require(whole.transactions.first { $0.description == "Lunch in Paris" }?.guid), units = try #require(whole.units)
        let accounts = try await { let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash")); return try await store.accounts() }()
        let book = ReportBook(accounts: accounts, transactions: whole.transactions.filter { $0.guid != lunch }, foreign: whole.foreign, closing: [], units: units)
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/currencies.json")))
            .filter { ["Balance Sheet", "Account Summary", "Income Statement"].contains($0.report) }
        #expect(cases.count >= 120)
        for one in cases {
            let lines: [ReportLine]
            switch one.report {
            case "Balance Sheet":
                var options = BalanceSheetOptions()
                options.table = one.table
                lines = try book.balanceSheet(on: #require(one.text("General/Balance Sheet Date")), options)
            case "Account Summary": lines = try whole.accountSummary(on: #require(one.text("General/Date")), one.table)
            default:
                var options = IncomeStatementOptions()
                options.table = one.table
                lines = try whole.incomeStatement(from: #require(one.text("General/Start Date")), to: #require(one.text("General/End Date")), options)
            }
            let mine = try lines.map { line in
                let words = try words(line)
                return [String(line.depth), words.text, words.amounts.first ?? ""]
            }
            // It mentions gains of less than half a cent, too.
            // And here its net income is not what stands above it: $4,913.73 less $487.95.
            let right = one.rows.map { $0.map { $0.text == "$4,425.77" ? "$4,425.78" : $0.text } }.filter { $0[1] != "Account title" && !($0[1].hasPrefix("Unrealized") && $0[2] == "$0.00") }
            #expect(mine == right, "\(one.report) \(one.options)")
        }
        // With it, the two sides are still the same.
        let sheet = try whole.balanceSheet(on: "2026-12-31")
        #expect(try dollars(sheet.last?.amounts.first ?? nil) == "$25,112.33" && sheet.contains { $0.kind == .total(.assets) && (try? dollars($0.amounts[0])) == "$25,112.33" })
        #expect(try whole.lacksPrices(on: "2026-12-31", .nearest) && !whole.lacksPrices(on: "2026-12-31", .averageCost) && !whole.lacksPrices(on: "2026-01-05", .nearest))
        let held = try whole.foreignAmounts(until: "2026-12-31"), paths = whole.paths()
        #expect(held.first { paths[$0.key] == "Assets:Broker:Acme" }?.value.amount == (try Money(num: 17, denom: 1)))
        #expect(held.first { paths[$0.key] == "Euro card" }.map { ($0.value.unit, try? $0.value.amount.formatted(fraction: 100)) } ?? ("", "") == ("EUR", "45.67"))
    }

    @Test("the trial balance, the capital and the cash flow count other currencies and shares as GnuCash does")
    func otherCurrencies() async throws {
        let book = try await book("currency-desktop"), url = Self.root.appendingPathComponent("Fixtures/answers/currencies.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url)).filter { ["Trial Balance", "Equity Statement", "Cash Flow"].contains($0.report) }
        #expect(cases.count == 88)
        let ids = Dictionary(uniqueKeysWithValues: book.paths().map { ($1.split(separator: ":").last.map(String.init) ?? "", $0) })
        for one in cases {
            let about: Comment = "\(one.report) \(one.options)", prices = one.table.prices
            func plain(_ text: String) -> String { text == "$0.00" ? "" : text }
            if one.report == "Trial Balance" {
                var options = TrialBalanceOptions()
                (options.variation, options.prices) = (one.text("General/Report variation") == "work-sheet" ? .workSheet : .current, prices)
                let lines = try book.trialBalance(from: #require(one.text("General/Start of Adjusting/Closing")), to: #require(one.text("General/Date of Report")), options)
                let right = one.rows.map { $0.map(\.text) }.drop { $0[0] != "Account Name" }.dropFirst().map { [$0[0]] + $0.dropFirst().map(plain) }
                // By what was paid nothing has gained, but the rounded accounts can be a cent apart, and the app says so.
                if prices == .averageCost, one.text("General/Date of Report") == "2026-12-31" {
                    let even = try #require(lines.first { $0.kind == .sums }).amounts
                    #expect(even[0] == even[1])
                    continue
                }
                func side(_ index: Int, of line: ReportLine) -> Bool { line.amounts.indices.contains(index) && line.amounts[index] != nil }
                let mine = try lines.map { line in
                    let amounts = try line.amounts.map(dollars).map(plain)
                    // Profit and gains fill the credit side of the first pair that has them, a loss the debit side of the income.
                    return switch line.kind {
                    case .net: [side(6, of: line) ? "Net Income" : "Net Loss"] + amounts.filter { !$0.isEmpty }
                    case .balanced: [""] + amounts.filter { !$0.isEmpty }
                    case .gains: [side(0, of: line) ? "Unrealized Losses" : "Unrealized Gains"] + amounts
                    default: [line.name] + amounts
                    }
                }
                let theirs = zip(lines, right).map { line, row in
                    // These have fewer cells there, so that nothing tells their columns.
                    line.kind == .net || line.kind == .balanced ? [row[0]] + row.dropFirst().filter { !$0.isEmpty && $0 != row[0] } : row
                }
                #expect(mine == theirs && lines.count == right.count, about)
                continue
            }
            let from = try #require(one.text("General/Start Date")), to = try #require(one.text("General/End Date"))
            var right = one.rows.map { $0.dropFirst().map(\.text) }, lines: [ReportLine]
            if one.report == "Cash Flow" {
                var options = CashFlowOptions()
                options.includesChildren = one.flag("Accounts/Always show sub-accounts", false)
                if case .names(let names) = one.options["Accounts/Account"] { options.accounts = Set(names.compactMap { ids[$0] }) }
                lines = try book.cashFlow(from: from, to: to, options)
            } else {
                var options = EquityStatementOptions()
                options.prices = prices
                lines = try book.equityStatement(from: from, to: to, options)
                (right[0][0], right[right.count - 1][0]) = ("Capital, before", "Capital, after")
            }
            if one.report == "Equity Statement", from != "2026-01-01" {
                // What GnuCash adds does not always lead from the first capital to the last. Here it does.
                let amounts = Dictionary(uniqueKeysWithValues: lines.map { ("\($0.kind)", $0.amounts[0] ?? .zero) })
                #expect(try Money.add(amounts["capitalBefore"] ?? .zero, amounts["growth"] ?? .zero).normalized() == amounts["capitalAfter"], about)
                func isWorked(_ row: [String]) -> Bool { row[0].hasPrefix("Unrealized") || row[0].hasSuffix("in capital") }
                right.removeAll(where: isWorked)
                lines.removeAll { $0.kind == .gains || $0.kind == .growth }
            }
            let mine = try lines.map { line in
                let words = try words(line), text = words.text.replacing(":", with: ".")
                return [line.kind == .gains ? text + " for Period" : text, words.amounts.first ?? ""]
            }
            #expect(mine == right, about)
        }
    }

    @Test("how capital grew and where money went is what GnuCash draws, for any accounts", arguments: ["Equity Statement", "Cash Flow"])
    func flows(report: String) async throws {
        let book = try await book(), cases = try answers().filter { $0.report == report }
        #expect(cases.count >= 15)
        let ids = Dictionary(uniqueKeysWithValues: book.paths().map { ($1.split(separator: ":").last.map(String.init) ?? "", $0) })
        for one in cases {
            let from = try #require(one.text("General/Start Date")), to = try #require(one.text("General/End Date"))
            func chosen(_ key: String) -> Set<Guid>? { if case .names(let names) = one.options[key] { Set(names.compactMap { ids[$0] }) } else { nil } }
            let lines: [ReportLine]
            if report == "Cash Flow" {
                var options = CashFlowOptions()
                (options.accounts, options.includesChildren) = (chosen("Accounts/Account"), one.flag("Accounts/Always show sub-accounts", false))
                lines = try book.cashFlow(from: from, to: to, options)
            } else {
                var options = EquityStatementOptions()
                options.accounts = chosen("Accounts/Accounts")
                lines = try book.equityStatement(from: from, to: to, options)
            }
            let mine = try lines.map { line in
                let words = try words(line)
                return [words.text.replacing(":", with: "."), words.amounts.first ?? ""]
            }
            // It has the day there.
            var right = one.rows.map { $0.dropFirst().map(\.text) }
            if report == "Equity Statement" { (right[0][0], right[right.count - 1][0]) = ("Capital, before", "Capital, after") }
            #expect(mine == right, "\(report) \(one.options)")
        }
    }

    @Test("the trial balance is what GnuCash draws, in all three forms")
    func trial() async throws {
        let book = try await book(), cases = try answers().filter { $0.report == "Trial Balance" }
        #expect(cases.count == 21)
        for one in cases {
            var options = TrialBalanceOptions()
            options.variation = switch one.text("General/Report variation") {
            case "pre-adj": .beforeAdjusting
            case "work-sheet": .workSheet
            default: .current
            }
            let lines = try book.trialBalance(from: #require(one.text("General/Start of Adjusting/Closing")), to: #require(one.text("General/Date of Report")), options)
            let rows = one.rows.map { $0.map(\.text) }.drop { $0[0] != "Account Name" }.dropFirst()
            #expect(lines.count == rows.count)
            for (line, row) in zip(lines, rows) {
                let amounts = try line.amounts.map(dollars)
                if line.kind == .net {
                    // GnuCash puts the first of the two under the adjustments. Here it stands where it belongs.
                    #expect(row[0].hasPrefix("Net ") && amounts.filter { !$0.isEmpty } == row.dropFirst().filter { $0.hasPrefix("$") })
                } else {
                    #expect([line.name] + amounts == row, "\(one.options)")
                }
            }
        }
    }

    /// What GnuCash 5.16 draws of this book with a second adjustment, which gives $20 of the rent back.
    @Test("on the work sheet adjustments can stay apart, and an account can be moved to the income statement")
    func merchandising() async throws {
        let book = try await book(), ids = Dictionary(uniqueKeysWithValues: book.paths().map { ($1.split(separator: ":").last.map(String.init) ?? "", $0) })
        let rent = try #require(ids["Rent"]), loan = try #require(ids["Loan"]), bank = try #require(ids["Bank"])
        let first = try #require(book.transactions.first { $0.description == "Adjusting Entries accrued rent" }), some = try Money(num: 20, denom: 1)
        let back = first.with(splits: first.splits.map { $0.with(value: $0.accountGuid == rent ? some.negated() : some) })
        let new = ReportBook(accounts: try await BookStore(url: Self.root.appendingPathComponent("Fixtures/books/reports-desktop.gnucash")).accounts(), transactions: book.transactions + [back])
        var options = TrialBalanceOptions()
        options.variation = .workSheet
        func row(_ name: String) throws -> [String] {
            let line = try #require(try new.trialBalance(from: "2026-01-01", to: "2026-12-31", options).last { $0.name == name && (!name.isEmpty || $0.kind == .sums) })
            return try line.amounts.map(dollars)
        }
        #expect(try row("Rent") == ["$970.00", "", "$30.00", "", "$1,000.00", "", "$1,000.00", "", "", ""])
        options.gross = [rent, loan]
        #expect(try row("Rent") == ["$970.00", "", "$50.00", "$20.00", "$1,000.00", "", "$1,000.00", "", "", ""])
        #expect(try row("Loan") == ["", "$2,070.00", "$20.00", "$50.00", "", "$2,100.00", "", "", "", "$2,100.00"])
        #expect(try row("") == ["$9,746.63", "$9,746.63", "$70.00", "$70.00", "$9,776.63", "$9,776.63", "$1,130.25", "$1,941.23", "$8,646.38", "$7,835.40"])
        options.incomeSummary = [bank]
        #expect(try row("Bank") == ["$7,420.00", "", "", "", "$7,420.00", "", "$7,420.00", "", "", ""])
    }

    @Test("a big book adds up in every report")
    func big() async throws {
        let book = try await book("gronewald-gl-2024-12")
        let sheet = try book.balanceSheet(on: "2024-12-31")
        let assets = try #require(sheet.first { $0.kind == .total(.assets) }?.amounts.first), other = try #require(sheet.last?.amounts.first)
        #expect(sheet.last?.kind == .liabilitiesAndEquity && assets == other && assets?.num != 0)
        let sums = try #require(try book.trialBalance(from: "2024-12-01", to: "2024-12-31").last)
        #expect(sums.kind == .sums && sums.amounts[0] == sums.amounts[1] && sums.amounts[0]?.num != 0)
    }

    @Test("a closing entry is known by GnuCash's mark, by its words, or by a pattern")
    func closing() async throws {
        let shop = Account(guid: SystemIDGenerator().guid(), name: "Shop", accountType: "INCOME", parentGuid: nil, hidden: false, placeholder: false)
        let bank = Account(guid: SystemIDGenerator().guid(), name: "Bank", accountType: "BANK", parentGuid: nil, hidden: false, placeholder: false)
        func entry(_ text: String, _ cents: Int64) throws -> StoredTransaction {
            .init(
                guid: SystemIDGenerator().guid(), date: "2026-01-01", description: text,
                splits: [
                    .init(accountGuid: bank.guid, value: try Money(num: cents, denom: 100)), .init(accountGuid: shop.guid, value: try Money(num: -cents, denom: 100)),
                ])
        }
        let all = try [entry("Sale", 100), entry("Year end", 10), entry("My closing entries", 1)]
        func net(_ closing: EntryPattern, marked: Set<Guid> = []) throws -> Money?? {
            var options = IncomeStatementOptions()
            options.closing = closing
            return try ReportBook(accounts: [shop, bank], transactions: all, closing: marked).incomeStatement(from: "2026-01-01", to: "2026-12-31", options).last?.amounts.first
        }
        #expect(try net(.closing) == Money(num: 110, denom: 100).normalized())
        #expect(try net(.closing, marked: [all[1].guid]) == Money(num: 1, denom: 1).normalized())
        #expect(try net(.init("closing", isCaseSensitive: true)) == Money(num: 110, denom: 100).normalized())
        #expect(try net(.init("Closing", isCaseSensitive: true)) == Money(num: 111, denom: 100).normalized())
        #expect(try net(.init("^(year|my) ", isRegularExpression: true)) == Money(num: 1, denom: 1).normalized())
        #expect(throws: ReportError.badPattern) { _ = try net(.init("(", isRegularExpression: true)) }
    }
}
