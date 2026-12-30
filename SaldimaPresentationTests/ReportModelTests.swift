// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On the book that GnuCash drew its own reports of. It is June 16, 2027.
@MainActor
@Suite("Reports on the screen, on paper and as a table")
struct ReportModelTests {
    private let phone = Phone()

    private func model(_ report: ReportName, _ change: (inout ReportChoices) -> Void = { _ in }) async throws -> ReportModel {
        if phone.books.open == nil {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Fixtures/books/reports-desktop.gnucash")
            _ = try await phone.books.add(Data(contentsOf: url), named: "Reports.gnucash", clock: phone.clock, ids: phone.ids)
        }
        let model = ReportModel(report, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        change(&model.choices)
        await model.load()
        #expect(model.trouble == nil)
        return model
    }

    private func text(_ model: ReportModel) -> [String] { model.rows.map { ([$0.title] + $0.amounts).joined(separator: " | ") } }

    @Test("a balance sheet of one day, in the app's words")
    func balanceSheet() async throws {
        let model = try await model(.balanceSheet) { $0.levels = 1 }
        #expect(model.title == "Balance sheet" && model.covers == "Dec 31, 2026" && model.isOfOneDay && model.columns.isEmpty && model.isChanged)
        #expect(text(model) == [
            "Assets | ", "Assets | $8,201.48", "Total assets | $8,201.48", "Liabilities | ", "Liabilities | $1,965.10", "Total liabilities | $1,965.10",
            "Equity | ", "Equity | $5,445.40", "Retained earnings | $790.98", "Total equity | $6,236.38", "Liabilities and equity | $8,201.48",
        ])
        #expect(model.rows[0].isHeading && model.rows[1].account != nil && model.rows[2].isTotal && model.rows[2].account == nil)
    }

    @Test("other currencies and shares are counted, with what they are in their own unit")
    func currencies() async throws {
        let phone = Phone(), url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        let model = ReportModel(.balanceSheet, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        await model.load()
        #expect(model.trouble == nil && model.hasOtherUnits && model.caveat == "Some foreign balances have no exchange rate and are not counted.")
        func row(_ title: String) -> [String] { model.rows.first { $0.title == title }.map { [$0.detail] + $0.amounts } ?? [] }
        #expect(row("Euro bank") == ["\u{20AC}2,050.50", "$2,419.59"] && row("Bank") == ["", "$19,305.90"] && row("Unrealized gains") == ["", "$581.44"])
        #expect(row("Total assets") == ["", "$25,112.33"] && row("Liabilities and equity") == ["", "$25,112.33"])
        #expect(row("Acme").first?.contains("17") == true && row("Acme").first?.contains("ACME") == true && row("Acme").last == "$2,228.06")
        (model.choices.prices, model.choices.showsOwnUnits) = (.averageCost, false)
        await model.load()
        #expect(model.caveat == nil && model.isChanged && row("Euro bank") == ["", "$2,202.94"] && row("Pounds") == ["", "$130.00"])
        // The rates that GnuCash lists for the same day.
        (model.choices.prices, model.choices.showsRates) = (.nearest, true)
        await model.load()
        #expect(model.hasRates && model.rows.suffix(7).map { "\($0.title) \($0.amounts.joined())" } == [
            "Exchange rates ", "1 EUR 1.18 USD", "1 GBP No price", "1 JPY 0.006441 USD", "1 KWD 3.363 USD", "1 ACME 131.0625 USD", "1 FUND 15.00 USD",
        ])
        #expect(model.csv.hasSuffix(",1 FUND,15.00\n") && model.html().contains("131.0625 USD"))
        model.choices.accounts = Set(model.rows.filter { ["Euro bank", "Bank"].contains($0.title) }.compactMap(\.account))
        await model.load()
        #expect(row("Total assets") == ["", "$21,725.49"] && row("Unrealized gains") == ["", "$160.00"] && row("1 EUR") == ["", "1.18 USD"] && row("1 ACME").isEmpty)
        model.choices.step = .year
        await model.load()
        #expect(row("Exchange rates") == [""] && row("1 EUR").count == 1 + model.columns.count)
        let worth = ReportModel(.netWorth, tools: phone.tools, clock: phone.clock, when: phone.when)
        worth.choose(.lastYear)
        worth.chart.step = .year
        await worth.load()
        #expect(worth.hasOtherUnits && worth.csv.contains("25112.33"))
        worth.prices = .averageCost
        await worth.load()
        #expect(worth.csv.contains("24474.84") && worth.isChanged)
        worth.chart.accounts = model.choices.accounts
        await worth.load()
        #expect(worth.csv.contains("21508.84"))
        let trial = ReportModel(.trialBalance, tools: phone.tools, clock: phone.clock, when: phone.when)
        trial.choose(.lastYear)
        await trial.load()
        #expect(trial.hasOtherUnits && !trial.isChanged && trial.caveat == nil && trial.rows.last?.amounts.first == trial.rows.last?.amounts.last)
        let flow = ReportModel(.cashFlow, tools: phone.tools, clock: phone.clock, when: phone.when)
        flow.choose(.lastYear)
        await flow.load()
        #expect(!flow.hasOtherUnits && flow.rows.contains { $0.title.hasSuffix("Euro sales") && $0.amounts == ["$978.08"] })
    }

    @Test("statements stand side by side, for every quarter or month")
    func sideBySide() async throws {
        let income = try await model(.incomeStatement) { ($0.step, $0.levels, $0.parents) = (.quarter, 1, .total) }
        #expect(income.isSideBySide && income.isChanged && income.canBeSideBySide)
        #expect(income.columns == ["Oct\u{A0}1\u{A0}\u{2013} Dec\u{A0}31,\u{A0}2026", "Jul\u{A0}1\u{A0}\u{2013} Sep\u{A0}30,\u{A0}2026", "Apr\u{A0}1\u{A0}\u{2013} Jun\u{A0}30,\u{A0}2026", "Jan\u{A0}1\u{A0}\u{2013} Mar\u{A0}31,\u{A0}2026"])
        #expect(text(income) == [
            "Income |  |  |  | ", "Income | $0.00 | $1,030.00 | $1.23 | $900.00", "Total income | $0.00 | $1,030.00 | $1.23 | $900.00",
            "Expenses |  |  |  | ", "Expenses | $0.00 | $140.00 | $50.00 | $950.25", "Total expenses | $0.00 | $140.00 | $50.00 | $950.25",
            "Net profit | $0.00 | $890.00 | \u{2212}$48.77 | \u{2212}$50.25",
        ])
        #expect(income.csv.contains("\n0,Net profit,0.00,890.00,-48.77,-50.25\n") && income.html().contains(">Oct\u{A0}1\u{A0}\u{2013} Dec\u{A0}31,\u{A0}2026</th>"))
        let months = try await model(.profitAndLoss) { ($0.step, $0.isNewestFirst, $0.hasWhole) = (.month, false, true) }
        #expect(months.columns.count == 13 && months.columns.first == "Jan 2026" && months.columns.last == "2026")
        #expect(months.rows.last?.amounts.last == "$790.98")
        let sheet = try await model(.balanceSheet) { ($0.step, $0.levels) = (.halfYear, 2) }
        #expect(sheet.columns == ["Dec 31, 2026", "Jul 1, 2026", "Jan 1, 2026"] && !sheet.isOfOneDay)
        #expect(sheet.rows.last?.amounts == ["$8,201.48", "$7,411.48", "$5,700.50"])
        #expect(sheet.rows.first { $0.account != nil }?.depth == 0)
        #expect(sheet.choices.parents == .total)
        sheet.choices.parents = .hidden
        #expect(sheet.choices.parents == .own)
        let weeks = ReportModel(.balanceSheet, tools: phone.tools, clock: phone.clock, when: phone.when)
        weeks.choose(.custom)
        let start = try #require(Day("2020-01-01"))
        weeks.pickedFrom = try #require(phone.when.date(of: start))
        weeks.choices.step = .week
        await weeks.load()
        #expect(weeks.trouble != nil && !weeks.isKnown)
    }

    @Test("the transactions of an account, with a column for each account that they touch")
    func breakdown() async throws {
        let model = try await model(.transactionBreakdown)
        #expect(model.nothingToDraw == "Choose an account." && !model.isChanged && model.title == "Transaction breakdown")
        let accounts = try await phone.tools.call(GetOverview()).accounts
        model.account = try #require(accounts.first { $0.name == "Rent" }).id
        await model.load()
        #expect(model.columns == ["Bank", "Card", "Loan", "Rent"] && model.isSideBySide && !model.isChanged && model.nothingToDraw == nil)
        #expect(text(model).last == "Total | \u{2212}$1,100.00 | \u{2212}$200.00 | $120.00 | $1,020.00")
        let first = try #require(model.rows.first)
        #expect(first.title == "Rent" && first.detail == "Mar 1, 2026" && first.amounts == ["\u{2212}$850.00", "", "", "$850.00"] && first.transaction?.title == "Rent")
        #expect(model.csv.hasPrefix("Date,Number,Description,Bank,Card,Loan,Rent\n2026-03-01,,Rent,-850.00,,,850.00\n") && model.html().contains("<small>Mar 1, 2026</small>"))
        model.choices.words = "Card"
        await model.load()
        #expect(model.columns == ["Bank", "Card", "Rent"] && model.isChanged)
        model.resetOptions()
        #expect(model.account != nil && !model.isChanged)
        model.account = try #require(accounts.first { $0.name == "Bank" }).id
        await model.load()
        #expect(model.trouble == .refused("These touch too many accounts. Take fewer days, or allow more columns under Options."))
    }

    @Test("every choice reaches the report")
    func choices() async throws {
        let usual = try await model(.balanceSheet)
        #expect(usual.rows.contains { $0.title == "Bank" && $0.depth == 2 && $0.amounts == ["$8,121.73"] } && !usual.isChanged)
        func differs(_ report: ReportName, _ change: (inout ReportChoices) -> Void) async throws {
            #expect(try await text(model(report, change)) != text(model(report)))
        }
        try await differs(.balanceSheet) { $0.levels = nil }
        try await differs(.balanceSheet) { $0.isFlat = true }
        try await differs(.balanceSheet) { $0.parents = .total }
        try await differs(.balanceSheet) { $0.hasSubtotals = true }
        try await differs(.balanceSheet) { $0.showsUnused = false }
        try await differs(.balanceSheet) { $0.blanksZeros = true }
        try await differs(.balanceSheet) { $0.hasEquityLast = false }
        try await differs(.balanceSheet) { $0.showsEarnings = true }
        #expect(try await model(.accountSummary) { $0.details = [.kind] }.rows.contains { $0.title == "Bank" && $0.detail == "Bank account" })
        try await differs(.balanceSheet) { $0.untitled = [.assets] }
        try await differs(.balanceSheet) { $0.untotalled = [.equity] }
        try await differs(.incomeStatement) { $0.hasIncomeFirst = false }
        try await differs(.profitAndLoss) { $0.closing.text = "Sale" }
        try await differs(.trialBalance) { $0.trial = .beforeAdjusting }
        let parents = try await model(.accountSummary) { $0.parents = .hidden }
        #expect(parents.rows.first?.amounts == [""])
        let broken = ReportModel(.incomeStatement, tools: phone.tools, clock: phone.clock, when: phone.when)
        broken.choices.closing.text = "("
        broken.choices.closing.isRegularExpression = true
        await broken.load()
        #expect(broken.trouble == .refused("The words for closing or adjusting entries are not a valid pattern."))
    }

    @Test("the trial balance has two columns, and its work sheet ten")
    func trial() async throws {
        let model = try await model(.trialBalance)
        #expect(model.columns == ["Debit", "Credit"] && text(model).last == "Total | $9,796.63 | $9,796.63")
        #expect(text(model).contains("Sales |  | $930.00"))
        let sheet = try await self.model(.trialBalance) { $0.trial = .workSheet }
        #expect(sheet.columns.count == 10 && sheet.columns[2] == "Adjustments, debit" && sheet.rows.allSatisfy { $0.amounts.count == 10 })
        #expect(sheet.rows.suffix(3).map(\.title) == ["Total", "Net profit", "Total"])
    }

    @Test("capital and cash flow, for all accounts or for those that were chosen")
    func flows() async throws {
        let equity = try await model(.equityStatement)
        #expect(text(equity) == [
            "Capital on Jan 1, 2026 | $5,655.40", "Net profit | $790.98", "Put in by the owners | $190.00", "Taken out by the owners | $400.00",
            "Change in capital | $580.98", "Capital on Dec 31, 2026 | $6,236.38",
        ])
        #expect(equity.rows.map(\.isTotal) == [true, false, false, false, true, true])
        let cash = try await model(.cashFlow)
        #expect(text(cash).first == "Money in from | " && text(cash).contains("Income:Sales | $930.00") && text(cash).last == "Difference | $2,500.98")
        let bank = try #require(try await phone.tools.call(GetOverview()).accounts.first { $0.name == "Bank" }?.id)
        let chosen = try await model(.cashFlow) { $0.accounts = [bank] }, below = try await model(.cashFlow) { ($0.accounts, $0.includesChildren) = ([bank], true) }
        #expect(text(chosen).contains("Assets:Current:Bank:Savings | $400.00") && !text(below).contains { $0.contains("Savings") })
    }

    @Test("a table for a spreadsheet has plain numbers, and what is typed cannot break it")
    func csv() async throws {
        let model = try await model(.incomeStatement) { $0.levels = 2 }
        let lines = model.csv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first == "Level,Name,Amount" && lines.contains("1,Sales,1930.00") && lines.contains("1,Auto,120.25"))
        #expect(lines.contains("0,Net profit,790.98"))
        #expect(try await self.model(.balanceSheet).csv.contains("\n1,Card,-154.90\n"))
        #expect(try await self.model(.trialBalance).csv.hasPrefix("Level,Name,Debit,Credit\n"))
        #expect(ReportModel.field("a, \"b\"") == "\"a, \"\"b\"\"\"" && ReportModel.field("=1+1") == "\"'=1+1\"" && ReportModel.field("-5.00") == "\"'-5.00\"")
    }

    @Test("on paper it says the same, and names cannot become a part of the page")
    func paper() async throws {
        let model = try await model(.balanceSheet), html = model.html()
        #expect(html.contains("Balance sheet") && html.contains("Dec 31, 2026") && html.contains("$8,121.73") && html.contains("dir=\"ltr\""))
        #expect(model.html(isRightToLeft: true).contains("dir=\"rtl\""))
        #expect(model.rows.allSatisfy { html.contains(PrintedPage.safe($0.title)) } && !html.contains("http"))
    }
}
