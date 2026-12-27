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
            "Assets | ", "Assets | $7,411.48", "Total assets | $7,411.48", "Liabilities | ", "Liabilities | $2,095.10", "Total liabilities | $2,095.10",
            "Equity | ", "Equity | $5,405.40", "Retained earnings | \u{2212}$89.02", "Total equity | $5,316.38", "Liabilities and equity | $7,411.48",
        ])
        #expect(model.rows[0].isHeading && model.rows[1].account != nil && model.rows[2].isTotal && model.rows[2].account == nil)
    }

    @Test("every choice reaches the report")
    func choices() async throws {
        let usual = try await model(.balanceSheet)
        #expect(usual.rows.contains { $0.title == "Bank" && $0.depth == 2 && $0.amounts == ["$7,311.73"] } && !usual.isChanged)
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
        #expect(model.columns == ["Debit", "Credit"] && text(model).last == "Total | $8,661.73 | $8,661.73")
        #expect(text(model).contains("Sales |  | $900.00"))
        let sheet = try await self.model(.trialBalance) { $0.trial = .workSheet }
        #expect(sheet.columns.count == 10 && sheet.columns[2] == "Adjustments, debit" && sheet.rows.allSatisfy { $0.amounts.count == 10 })
        #expect(sheet.rows.suffix(3).map(\.title) == ["Total", "Net profit", "Total"])
    }

    @Test("a table for a spreadsheet has plain numbers, and what is typed cannot break it")
    func csv() async throws {
        let model = try await model(.incomeStatement) { $0.levels = 2 }
        let lines = model.csv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first == "Level,Name,Amount" && lines.contains("1,Sales,900.00") && lines.contains("1,Auto,90.25"))
        #expect(lines.contains("0,Net profit,-89.02"))
        #expect(try await self.model(.trialBalance).csv.hasPrefix("Level,Name,Debit,Credit\n"))
        #expect(ReportModel.field("a, \"b\"") == "\"a, \"\"b\"\"\"" && ReportModel.field("=1+1") == "\"'=1+1\"" && ReportModel.field("-5.00") == "\"'-5.00\"")
    }

    @Test("on paper it says the same, and names cannot become a part of the page")
    func paper() async throws {
        let model = try await model(.balanceSheet), html = model.html()
        #expect(html.contains("Balance sheet") && html.contains("Dec 31, 2026") && html.contains("$7,311.73") && html.contains("dir=\"ltr\""))
        #expect(model.html(isRightToLeft: true).contains("dir=\"rtl\""))
        #expect(model.rows.allSatisfy { html.contains(PrintedPage.safe($0.title)) } && !html.contains("http"))
    }
}
