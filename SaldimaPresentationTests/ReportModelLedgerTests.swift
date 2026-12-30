// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On the book that GnuCash drew its own lists of transactions of. It is June 16, 2027.
@MainActor
@Suite("Reports that list transactions")
struct ReportModelLedgerTests {
    private let phone = Phone()

    private func model(_ report: ReportName, _ change: (inout LedgerChoices) -> Void = { _ in }) async throws -> ReportModel {
        if phone.books.open == nil {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Fixtures/books/ledger-desktop.gnucash")
            _ = try await phone.books.add(Data(contentsOf: url), named: "Ledger.gnucash", clock: phone.clock, ids: phone.ids)
        }
        let model = ReportModel(report, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        change(&model.ledger)
        await model.load()
        #expect(model.trouble == nil)
        return model
    }

    private func id(_ name: String) async throws -> Guid {
        if phone.books.open == nil { _ = try await model(.generalLedger) }
        return try #require(try await phone.tools.call(GetOverview()).accounts.first { $0.name == name }?.id)
    }

    private func text(_ model: ReportModel) -> [String] {
        model.rows.map { [$0.title, $0.detail, $0.amounts[0], $0.balance].filter { !$0.isEmpty }.joined(separator: " | ") }
    }

    @Test("each transaction with its details, in the account that it is in")
    func transactions() async throws {
        let cash = try await id("Cash"), model = try await model(.transactionReport) { $0.accounts = [cash] }
        #expect(model.title == "Transaction report" && !model.isOfOneDay && model.isChanged)
        #expect(text(model) == [
            "Cash",
            "Sale, some in cash | Feb 14, 2026 \u{B7} 11 \u{B7} in the drawer \u{B7} Several accounts | $50.00",
            "Shop and paper | Mar 3, 2026 \u{B7} Several accounts | \u{2212}$30.10",
            "Between accounts | Jun 30, 2026 \u{B7} Bank | $40.00",
            "Total Cash | $59.90", "Total | $59.90",
        ])
        #expect(model.rows[0].isHeading && model.rows[4].isTotal && model.rows.map(\.depth) == [0, 1, 1, 1, 0, 0])
        #expect(model.rows[1].transaction?.title == "Sale, some in cash" && model.rows[1].account == nil && model.rows[0].transaction == nil)
    }

    @Test("the general ledger carries the balance, and the reconciliation report adds up both sides")
    func others() async throws {
        let bank = try await id("Bank"), ledger = try await model(.generalLedger) { $0.accounts = [bank] }
        #expect(text(ledger).prefix(3) == ["1200 Bank | Before: $2,200.00", "Rent | Jan 2, 2026 | \u{2212}$800.00 | $1,400.00", "Sale to Ann | Jan 5, 2026 | $450.00 | $1,850.00"])
        #expect(text(ledger).last == "Total 1200 Bank | \u{2212}$1,386.82")
        let all = try await model(.generalLedger)
        #expect(!all.isChanged && all.rows.contains { $0.title == "4100 Sales" } && all.rows.contains { $0.title == "Owed to us" })
        let reconciled = try await model(.reconciliationReport) { $0.accounts = [bank] }
        #expect(text(reconciled).first == "Reconciled" && text(reconciled).contains("Total Reconciled | Money in: $451.17 \u{B7} Money out: $800.00 | \u{2212}$348.83"))
        #expect(!(try await model(.transactionReport)).rows.contains { $0.title == "Sales" })
    }

    @Test("every choice reaches the report")
    func choices() async throws {
        let bank = try await id("Bank"), sales = try await id("Sales")
        func texts(_ change: (inout LedgerChoices) -> Void) async throws -> [String] {
            let shown = try await model(.transactionReport) {
                $0.accounts = [bank, sales]
                change(&$0)
            }
            return text(shown) + [shown.csv, shown.html()]
        }
        let usual = try await texts { _ in }
        let changes: [(inout LedgerChoices) -> Void] = [
            { $0.accounts = [bank] }, { $0.first = .init(.date) }, { $0.first.isDescending = true }, { $0.second = .init(.amount) },
            { $0.second = .init(.date, period: .quarter) }, { $0.first.hasSubtotals = false }, { $0.day = .reconciled }, { $0.signs = .asInTheBook },
            { $0.with = [sales] }, { $0.without = [sales] }, { $0.accountSearch.text = "sales" }, { $0.search.text = "RENT" }, { $0.state = .cleared },
            { $0.voids = .with }, { $0.voids = .only }, { $0.hasOtherSides = true }, { $0.columns = [.day] }, { $0.columns.insert(.balance) },
            { $0.columns.insert(.running) }, { $0.columns.insert(.entered) }, { $0.columns.insert(.reconciled) }, { $0.columns.insert(.account) },
            { $0.columns.remove(.notes) }, { $0.columns = [] }, { $0.hasDebitAndCredit = false }, { $0.hasFullNames = true }, { $0.hasCodes = true }, { $0.hasGrandTotal = false },
            { $0.hasOnlyTotals = true }, { $0.hasSummary = true }, { $0.search.text = "rent"; $0.search.excludes = true },
            { $0.search.text = "^(R|S)"; $0.search.isRegularExpression = true }, { $0.search.text = "RENT"; $0.search.ignoresCase = false },
        ]
        var seen: [[String]] = [usual]
        for (index, change) in changes.enumerated() {
            let found = try await texts(change)
            #expect(!seen.contains(found), "\(index)")
            seen.append(found)
        }
        let ledger = try await model(.generalLedger) { $0.hasCodes = false }
        #expect(ledger.isChanged)
        ledger.resetOptions()
        #expect(!ledger.isChanged)
        ledger.ledger.search.text = "("
        ledger.ledger.search.isRegularExpression = true
        await ledger.load()
        #expect(ledger.trouble == .refused("The words to look for are not a valid pattern.") && !ledger.isKnown)
    }

    /// GnuCash puts all of them together below the name of one.
    @Test("accounts without a code stay apart, and a total reads like its lines")
    func withoutCodes() async throws {
        let bank = try await id("Bank"), sales = try await id("Sales"), codeless = Phone()
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/books/reports-desktop.gnucash")
        _ = try await codeless.books.add(Data(contentsOf: url), named: "Reports.gnucash", clock: codeless.clock, ids: codeless.ids)
        for key in [LedgerChoices.Key.accountCode, .otherAccountCode] {
            let model = ReportModel(.generalLedger, tools: codeless.tools, clock: codeless.clock, when: codeless.when)
            model.choose(.lastYear)
            model.ledger.first.key = key
            await model.load()
            let headings = model.rows.filter(\.isHeading).map(\.title)
            #expect(headings.count > 3 && Set(headings).count == headings.count, "\(headings)")
        }
        let model = try await model(.transactionReport) { $0.accounts = [sales] }
        #expect(text(model).suffix(2) == ["Total Sales | $1,120.50", "Total | $1,120.50"])
        let both = try await self.model(.transactionReport) { $0.accounts = [bank, sales] }
        #expect(text(both).last == "Total | \u{2212}$2,507.32")
        let side = try await self.model(.transactionReport) { ($0.accounts, $0.hasSummary, $0.hasOnlyTotals) = ([bank, sales], true, true) }
        #expect(text(side).prefix(3) == ["Bank | \u{2212}$1,386.82", "Sales | $1,120.50", "Total | \u{2212}$2,507.32"])
    }

    @Test("a closing entry is there only when it is wanted")
    func closing() async throws {
        let rent = try await id("Rent")
        func titles(_ closing: LedgerChoices.Which) async throws -> [String] {
            let model = ReportModel(.transactionReport, tools: phone.tools, clock: phone.clock, when: phone.when)
            model.choose(.custom)
            let start = try #require(Day("2025-01-01"))
            model.pickedFrom = try #require(phone.when.date(of: start))
            (model.ledger.accounts, model.ledger.closing) = ([rent], closing)
            await model.load()
            return model.rows.map(\.title)
        }
        #expect(try await !titles(.without).contains("Closing Entries"))
        #expect(try await titles(.with).contains("Closing Entries"))
        #expect(try await titles(.only) == ["Rent", "Closing Entries", "Total Rent", "Total"])
    }

    @Test("a table for a spreadsheet, and one on paper")
    func tables() async throws {
        let cash = try await id("Cash"), model = try await model(.transactionReport) { $0.accounts = [cash] }
        #expect(model.csv == """
            Group,Date,Number,Description,Memo,Other account,Debit,Credit
            Cash,,,,,,,
            ,2026-02-14,11,"Sale, some in cash",in the drawer,Several accounts,50.00,
            ,2026-03-03,,Shop and paper,,Several accounts,,30.10
            ,2026-06-30,,Between accounts,,Bank,40.00,
            Total Cash,,,,,,59.90,
            Total,,,,,,59.90,

            """)
        let html = model.html()
        #expect(html.contains("Transaction report") && html.contains("<td colspan=\"5\" style=\"padding-left: 0pt\">Cash</td>") && html.contains("Sale, some in cash"))
        #expect(html.contains("<td class=\"n\">$50.00</td>") && !html.contains("http"))
        let side = try await self.model(.transactionReport) { ($0.accounts, $0.hasSummary, $0.second) = ([cash], true, .init(.date)) }
        #expect(side.html().contains("<th class=\"n\">February 2026</th>") && side.html().contains("<td class=\"n\">$19.97</td>"))
        #expect(text(side).prefix(5) == ["Cash | $59.90", "February 2026 | $50.00", "March 2026 | \u{2212}$30.10", "June 2026 | $40.00", "Average | $19.97"])
    }

    @Test("the journal has every transaction once, with its sides below it")
    func journal() async throws {
        let model = try await model(.generalJournal)
        #expect(text(model).prefix(3) == ["Paper shop | Jan 2, 2026 \u{B7} Ask for a discount", "Paper | two boxes | $25.99", "Card | $25.99"])
        #expect(model.rows.prefix(3).map(\.depth) == [0, 1, 1] && model.rows[0].transaction?.title == "Paper shop")
        #expect(text(model).last?.hasPrefix("Total | Debit: $") == true && !model.isChanged)
        #expect(model.csv.hasPrefix("Group,Date,Description,Memo,Account,Debit,Credit\n,2026-01-02,Paper shop,Ask for a discount,,,\n,,,two boxes,Paper,25.99,\n,,,,Card,,25.99\n"))
    }

    @Test("an account's own report has what is voided too, and adds up both sides")
    func register() async throws {
        let sales = try await id("Sales"), model = ReportModel(.register, of: sales, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        await model.load()
        #expect(!model.isChanged && model.trouble == nil)
        #expect(text(model)[3] == "Sale to Ann | Feb 16, 2026 \u{B7} 12 \u{B7} Bank \u{B7} Voided | $0.00 | $820.50")
        #expect(text(model).last == "Total | Debit: $0.00 \u{B7} Credit: $1,120.50 | $1,120.50")
        #expect(!ReportModel.groups.flatMap(\.reports).contains(.register))
    }

    @Test("sales, purchases and the tax on both, for the quarter that is over")
    func taxes() async throws {
        let taxed = Phone(), url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/books/gst-desktop.gnucash")
        _ = try await taxed.books.add(Data(contentsOf: url), named: "Tax.gnucash", clock: taxed.clock, ids: taxed.ids)
        let accounts = try await taxed.tools.call(GetOverview()).accounts
        func ids(_ names: [String]) -> Set<Guid> { Set(accounts.filter { names.contains($0.name) }.map(\.id)) }
        let model = ReportModel(.taxStatement, tools: taxed.tools, clock: taxed.clock, when: taxed.when)
        #expect(model.period == .lastQuarter)
        model.choose(.lastYear)
        model.ledger.taxes = ids(["Tax on sales", "City tax", "Tax on purchases"])
        await model.load()
        let first = try #require(model.rows.first)
        #expect(first.title == "Sale with tax" && first.amounts == [""])
        #expect(first.parts == [.init(title: "Sales with tax", amount: "$110.00"), .init(title: "Sales without tax", amount: "$100.00"), .init(title: "Tax on sales", amount: "$10.00")])
        #expect(model.rows.last?.parts.map(\.title) == ["Sales with tax", "Sales without tax", "Tax on sales", "Purchases with tax", "Purchases without tax", "Tax on purchases"])
        #expect(model.csv.hasPrefix("Group,Date,Number,Description,Memo,Sales with tax,"))
        var seen = [model.csv]
        for change: (inout LedgerChoices) -> Void in [
            { $0.taxDetails = [.eachSale] }, { $0.taxDetails = [.eachPurchase] }, { $0.taxDetails = [.eachTax] }, { $0.taxDetails = [.grossBalance] },
            { $0.taxDetails = [.netBalance] }, { $0.taxDetails = [.payable] }, { $0.taxForm = .australia }, { $0.taxForm = .unitedKingdom },
            { $0.sales = [] }, { $0.purchases = [] }, { $0.taxes = [] }, { $0.first.period = .month },
        ] {
            let before = model.ledger
            change(&model.ledger)
            await model.load()
            #expect(model.trouble == nil && !seen.contains(model.csv))
            seen.append(model.csv)
            model.ledger = before
        }
    }

    @Test("each currency by itself, with shares, prices and codes")
    func ownUnits() async throws {
        let phone = Phone(), url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        let model = ReportModel(.transactionReport, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        model.ledger.columns = [.day, .description, .shares, .price, .running]
        (model.ledger.keepsUnits, model.ledger.hasSummary) = (true, true)
        await model.load()
        #expect(model.trouble == nil && model.caveat == nil)
        let totals = model.rows.filter { $0.title == "Total" }.compactMap(\.amounts.first)
        // One for each unit in the summary and at the end.
        #expect(Set(totals).count * 2 == totals.count, "\(totals)")
        #expect(totals.contains("ACME 17.0000") && totals.contains("KWD 100.125") && totals.contains("$19,305.90"), "\(totals)")
        #expect(model.rows.contains { $0.title == "More Acme" && $0.detail.contains("12 at 110.00 USD") && $0.amounts[0].contains("ACME") })
        #expect(model.rows.contains { $0.title == "Euros sold" && $0.detail.contains("-500 at 1.18 USD") })
        #expect(model.csv.contains("ACME") && model.html().contains("110.00 USD"))
        (model.ledger.columns, model.ledger.keepsUnits) = ([.day, .description, .price, .accountCode, .otherAccountCode, .invoice], false)
        await model.load()
        #expect(model.rows.contains { $0.title == "More Acme" && $0.detail.contains("At 110.00 USD") } && model.rows.filter { $0.title == "Total" }.count == 2)
    }
}
