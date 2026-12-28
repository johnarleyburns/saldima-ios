// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Every cell that GnuCash 5.5 drew, from scripts/gst-answers.py.
@Suite("Sales tax statement, journal and register")
struct SalesTaxReportTests {
    typealias Case = LedgerReportTests.Case

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let plain: ReportBook.Order = {
        $0 == $1 ? .orderedSame : Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) ? .orderedAscending : .orderedDescending
    }

    private struct Opened {
        let book: ReportBook
        let details: [Guid: TransactionDetails]
        let descriptions: [Guid: String]
        let paths: [Guid: String]
        let ids: [String: Guid]
    }

    private static func open(_ name: String) async throws -> Opened {
        let store = try BookStore(url: root.appendingPathComponent("Fixtures/books/\(name).gnucash"))
        let book = try await store.reportBook(), paths = book.paths(separator: "."), accounts = try await store.accounts()
        let details = try await store.transactionDetails(in: Set(paths.keys))
        await store.close()
        var descriptions: [Guid: String] = [:]
        func walk(_ accounts: [Account]) { for account in accounts { descriptions[account.guid] = account.description; walk(account.children) } }
        walk(accounts)
        let ids = Dictionary(uniqueKeysWithValues: paths.map { (String($1.split(separator: ".").last ?? ""), $0) })
        return Opened(book: book, details: details, descriptions: descriptions, paths: paths, ids: ids)
    }

    private static func cases(_ report: String) throws -> [Case] {
        struct One: Decodable { let report: String, options: [String: LedgerReportTests.Choice], rows: [[String]] }
        return try JSONDecoder().decode([One].self, from: Data(contentsOf: root.appendingPathComponent("Fixtures/answers/gst.json")))
            .filter { $0.report == report }.map { Case(report: $0.report, options: $0.options, table: [], rows: $0.rows) }
    }

    private static func dollars(_ money: Money?) throws -> String {
        guard let money else { return "" }
        let text = try money.formatted(fraction: 100), isNegative = text.hasPrefix("-"), parts = (isNegative ? text.dropFirst() : text[...]).split(separator: ".")
        var whole = String(parts[0]), groups: [String] = []
        while whole.count > 3 {
            groups.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(3)
        }
        return (isNegative ? "-$" : "$") + ([whole] + groups).joined(separator: ",") + "." + parts[1]
    }

    private static func day(_ day: String) -> String { day.count == 10 ? "\(day.dropFirst(5).prefix(2))/\(day.suffix(2))/\(day.dropFirst(2).prefix(2))" : "" }

    /// Nothing at the end of a row counts: GnuCash's own rows are of different lengths there.
    private static func trimmed(_ rows: [[String]]) -> [[String]] {
        rows.map { row in row.reversed().drop { $0.isEmpty }.reversed().map { $0 } }.filter { !$0.isEmpty }
    }

    private static func compare(_ one: Case, _ mine: [[String]], _ place: SourceLocation = #_sourceLocation) {
        let (mine, right) = (trimmed(mine), trimmed(one.rows))
        guard mine != right else { return }
        let first = zip(mine, right).enumerated().first { $0.element.0 != $0.element.1 }
        Issue.record(
            "\(one.report) \(one.options)\nline \(first?.offset ?? -1) of \(mine.count), \(right.count)\nmine  \(first?.element.0 ?? [])\nright \(first?.element.1 ?? [])",
            sourceLocation: place)
    }

    private static let boxes = [
        "G1": "G1 Total Sales inc GST", "1A": "1A GST on Sales", "1B": "1B GST on Purchases", "1": "Box 1 VAT Sales",
        "2": "Box 2 VAT Goods Purchases from EU to NI", "3": "Box 3 VAT Output", "4": "Box 4 VAT Purchases", "5": "Box 5 VAT Difference",
        "6": "Box 6 Tot Sales", "7": "Box 7 Tot Purchases", "8": "Box 8 Net Goods Sales from NI to EU", "9": "Box 9 Net Goods Purchases from EU to NI",
    ]

    @Test("the tax statement is what GnuCash draws, also as the forms of Australia and the UK")
    func taxes() async throws {
        let cases = try Self.cases("Income and GST Statement"), opened = try await Self.open("gst-desktop"), (book, ids) = (opened.book, opened.ids)
        #expect(cases.count > 60)
        for one in cases {
            func accounts(_ key: String) -> [Guid] { (one.names("Accounts/\(key)") ?? []).compactMap { ids[$0] } }
            func flag(_ key: String) -> Bool { one.flag("Format/\(key)", false) }
            var tax = TaxOptions(sales: accounts("Sales"), purchases: accounts("Purchases"), taxes: accounts("Tax Accounts"))
            tax.form = ["au-bas": .australia, "uk-vat": .unitedKingdom][one.text("Format/Report Format") ?? ""] ?? .plain
            tax.euTaxes = Set(opened.descriptions.filter { TaxOptions.isEUTax($0.value) }.keys)
            tax.euGoods = Set(opened.descriptions.filter { TaxOptions.isEUGoods($0.value) }.keys)
            (tax.hasEachSale, tax.hasEachPurchase, tax.hasEachTax) =
                (flag("Individual sales columns"), flag("Individual purchases columns"), flag("Individual tax columns"))
            (tax.hasGrossBalance, tax.hasNetBalance, tax.hasPayable) = (flag("Gross Balance"), flag("Net Balance"), flag("Tax payable"))
            var options = tax.ledger
            let keys: [String: LedgerOptions.Key] = ["account-name": .account, "description": .description]
            if let key = one.text("Sorting/Primary Key").flatMap({ keys[$0] }) { options.first = .init(key) }
            if let period = one.text("Sorting/Primary Subtotal for Date Key") { options.first.period = period == "monthly" ? .month : .quarter }
            options.voids = ["void-only": .only, "both": .with][one.text("Filter/Void Transactions") ?? ""] ?? .without

            let lines = try book.ledger(
                from: #require(one.text("General/Start Date")), to: #require(one.text("General/End Date")), options, details: opened.details, order: Self.plain)
            let hasGroups = options.first.makesGroups, hasNumber = one.flag("Display/Num", true), hasNotes = one.flag("Display/Notes", true)
            let titles = book.taxColumns(tax).map { column -> String in
                switch column {
                case .grossSales: "Gross Sales"
                case .netSales: "Net Sales"
                case .salesTax: "Tax on Sales"
                case .grossPurchases: "Gross Purchases"
                case .netPurchases: "Net Purchases"
                case .purchaseTax: "Tax on Purchases"
                case .grossBalance: "Gross Balance"
                case .netBalance: "Net Balance"
                case .payable: "Tax payable"
                case .sale(let id), .purchase(let id): String(opened.paths[id]?.split(separator: ".").last ?? "")
                case .box(let box): Self.boxes[box] ?? box
                }
            }
            func words(_ group: LedgerLine.Group) -> String {
                switch group {
                case .account(let id): return String(opened.paths[id]?.split(separator: ".").last ?? "")
                case .text(let text): return text
                case .period(.quarter, let from, _): return "Q\((Int(from.dropFirst(5).prefix(2)) ?? 1) / 3 + 1) \(from.prefix(4))"
                case .period(_, let from, _): return "\(["January", "February", "March", "April"][(Int(from.dropFirst(5).prefix(2)) ?? 1) - 1]) \(from.prefix(4))"
                case .split, .state: return ""
                }
            }
            let words3 = hasNumber ? 4 : 3
            var rows = [(hasGroups ? [""] : []) + ["Date"] + (hasNumber ? ["Num"] : []) + ["Description", hasNotes ? "Memo/Notes" : "Memo"] + titles]
            for line in lines {
                let amounts = try line.columns.map(Self.dollars)
                switch line.kind {
                case .heading(_, let group): rows.append([words(group)])
                case .entry, .otherSide:
                    rows.append(
                        (hasGroups ? [""] : []) + [Self.day(line.day)] + (hasNumber ? [line.number] : [])
                            + [line.description, line.memo.isEmpty && hasNotes ? line.notes : line.memo] + amounts)
                // GnuCash draws no total without an amount.
                case .total where amounts.allSatisfy(\.isEmpty): continue
                case .total(_, let group): rows.append(["", "Total For " + words(group)] + Array(repeating: "", count: words3 - 1) + amounts)
                case .grandTotal:
                    if one.flag("Display/Grand Total", true) { rows.append(["Grand Total"] + Array(repeating: "", count: words3 - 1 + (hasGroups ? 1 : 0)) + amounts) }
                }
            }
            Self.compare(one, lines.isEmpty ? [] : rows)
        }
    }

    @Test("the journal has every transaction once, with all of its sides")
    func journal() async throws {
        let cases = try Self.cases("General Journal"), opened = try await Self.open("ledger-desktop")
        #expect(cases.count > 10)
        let lines = try opened.book.journal(from: "0000-01-01", to: "9999-12-31", details: opened.details, order: Self.plain)
        for one in cases {
            func shows(_ key: String, _ usual: Bool) -> Bool { one.flag("Display/\(key)", usual) }
            let isSingle = one.text("Display/Amount") == "single"
            func row(_ day: String, _ number: String, _ text: String, _ account: String, _ amounts: [String]) -> [String] {
                (shows("Date", true) ? [day] : []) + (shows("Num", false) ? [number] : []) + [text] + (shows("Account", true) ? [account] : []) + amounts
            }
            func sides(_ line: LedgerLine) throws -> [String] {
                guard let amount = line.amount else { return [] }
                if isSingle { return [try Self.dollars(line.shown)] }
                return amount.num > 0 ? [try Self.dollars(amount), ""] : ["", try Self.dollars(amount.negated())]
            }
            var rows = [row("Date", "Num", "Description", "Account", isSingle ? ["Amount"] : ["Debit", "Credit"])]
            for line in lines {
                switch line.kind {
                case .entry:
                    rows.append(row(Self.day(line.day), line.number, line.description, "", []))
                    if !line.notes.isEmpty { rows.append(row("", "", line.notes, "", [])) }
                case .otherSide: rows.append(row("", "", line.memo, line.account.flatMap { opened.paths[$0] } ?? "", try sides(line)))
                case .grandTotal:
                    // GnuCash has them whether they are asked for or not.
                    rows.append(["Total Debits", try Self.dollars(line.moneyIn)])
                    rows.append(["Total Credits", try Self.dollars(isSingle ? line.moneyOut?.negated() : line.moneyOut)])
                default: Issue.record("no groups here")
                }
            }
            Self.compare(one, rows)
        }
    }

    @Test("the register of an account, with its balance and what came in and went out")
    func register() async throws {
        let cases = try Self.cases("Register"), opened = try await Self.open("ledger-desktop")
        #expect(cases.count == 16)
        for one in cases {
            let name = try #require(one.text("Account")), id = try #require(opened.ids[name]), isSingle = one.text("Display/Amount") == "single"
            let lines = try opened.book.ledger(from: "0000-01-01", to: "9999-12-31", .register([id]), details: opened.details, order: Self.plain)
            var rows = [["Date", "Num", "Description", "Memo", "Transfer"] + (isSingle ? ["Amount"] : ["Debit", "Credit"]) + ["Balance"]]
            for line in lines {
                switch line.kind {
                case .entry:
                    let other = switch line.other {
                    case .split: "-- Split Transaction --"
                    case .account(let id): opened.paths[id] ?? ""
                    case nil: ""
                    }
                    let amount = try #require(line.amount), text = try Self.dollars(amount.num > 0 ? amount : amount.negated())
                    rows.append(
                        [Self.day(line.day), line.number, line.description, line.memo, other]
                            + (isSingle ? [try Self.dollars(line.shown)] : amount.num > 0 ? [text, ""] : ["", text]) + [try Self.dollars(line.balance)])
                case .grandTotal:
                    let (came, went) = (try #require(line.moneyIn), try #require(line.moneyOut)), isTurned = opened.book.parts[id]?.isCreditNormal ?? false
                    if came.num != 0 { rows.append(["Total Debits", try Self.dollars(isSingle && isTurned ? came.negated() : came)]) }
                    if went.num != 0 { rows.append(["Total Credits", try Self.dollars(isSingle && !isTurned ? went.negated() : went)]) }
                default: Issue.record("no groups here")
                }
            }
            Self.compare(one, rows)
        }
    }
}
