// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On the book that GnuCash drew its own budget reports of. It is June 16, 2027, after all of them.
@MainActor
@Suite("Budget reports on the screen, on paper and as a table")
struct ReportModelBudgetTests {
    private let phone = Phone()

    private func model(_ report: ReportName, _ budget: String = "Year 2026", _ change: (ReportModel) -> Void = { _ in }) async throws -> ReportModel {
        if phone.books.open == nil {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/budget-desktop.gnucash")
            _ = try await phone.books.add(Data(contentsOf: url), named: "Budgets.gnucash", clock: phone.clock, ids: phone.ids)
        }
        let model = ReportModel(report, tools: phone.tools, clock: phone.clock, when: phone.when)
        await model.load()
        model.chooseBudget(try #require(model.budgets.first { $0.name == budget }).id)
        await model.load()
        change(model)
        await model.load()
        #expect(model.trouble == nil)
        return model
    }

    private func text(_ model: ReportModel) -> [String] {
        model.rows.map { row in ([row.title] + row.amounts + row.parts.map { "\($0.title) \($0.amount)" }).filter { !$0.isEmpty }.joined(separator: " | ") }
    }

    @Test("some periods together on the screen, and each by itself in a spreadsheet")
    func report() async throws {
        let model = try await model(.budgetReport) { model in
            model.lastPeriod = 3
            model.firstPeriod = 2
        }
        #expect(model.budgets.count == 3 && model.covers == "Year 2026 \u{B7} March 2026 \u{2013} April 2026" && !model.isChanged)
        // As in GnuCash 5.16, with periods 3 to 4 and a column of totals.
        #expect(text(model).contains("Expenses | $950.25 | Planned $1,840.00 | Difference $889.75"))
        #expect(text(model).contains("Income | $1.23 | Planned $1,852.00 | Difference $1,850.77") && !text(model).contains { $0.hasPrefix("Gas") })
        let lines = model.csv.split(separator: "\n")
        #expect(lines[0].hasPrefix("Name,\"March 2026, Planned\",\"March 2026, Happened\",\"March 2026, Difference\",\"April 2026, Planned\""))
        #expect(lines.contains("Rent,850.00,850.00,0.00,850.00,0.00,850.00,1700.00,850.00,850.00"))
        #expect(model.html().contains("<td class=\"n\">$1,840.00</td>"))
        model.choices.levels = nil
        #expect(model.isChanged)
        await model.load()
        #expect(text(model).contains { $0.hasPrefix("Gas") })
        model.resetOptions()
        #expect(!model.isChanged && model.choices.levels == 2)
        await model.load()
        #expect(model.firstPeriod == 2 && model.lastPeriod == 3)
    }

    @Test("the statements if all goes as planned")
    func statements() async throws {
        let income = try await model(.budgetIncome) { $0.lastPeriod = 3; $0.firstPeriod = 1 }
        #expect(text(income).last == "Net profit | $73.00" && text(income).contains("Rent | $2,550.00"))
        let balance = try await model(.budgetBalance, "Quarters")
        #expect(text(balance).last == "Liabilities and equity | \u{2212}$799.50" && text(balance).contains("Assets not placed yet | \u{2212}$9,900.00"))
        #expect(!balance.hasPeriods && balance.csv.contains("\"Assets, before\",8600.50"))
        let short = try await model(.budgetBalance, "Quarters") { $0.budgeting.tellsNew = false }
        #expect(short.isChanged && !text(short).contains { $0.hasPrefix("Assets, before") })
    }

    @Test("one period by account, and one account over time")
    func others() async throws {
        let flow = try await model(.budgetFlow) { $0.firstPeriod = 1 }
        #expect(!flow.hasRange && flow.covers.hasSuffix("February 2026"))
        #expect(text(flow).contains("Liabilities:Loan | $2,000.00 | Planned $2,000.00 | Difference $0.00"))
        #expect(text(flow).contains("Total: Expenses | $0.00 | Planned $890.00 | Difference $890.00"))
        let chart = try await model(.budgetChart)
        #expect(text(chart).last == "December 2026 | $1,140.25 | Planned $10,615.50 | Difference $9,475.25")
        let picture = try #require(chart.picture)
        #expect(picture.kind == .bars && picture.series.map(\.name) == ["Planned", "Happened"] && picture.labels.first == "Jan 1" && picture.series[1].values.last == 1140.25)
        let each = try await model(.budgetChart) { $0.budgeting.addsUp = false }
        #expect(each.isChanged && text(each).last == "December 2026 | $0.00 | Planned $890.00 | Difference $890.00")
    }

    @Test("without a budget it says where to make one")
    func none() async throws {
        try await phone.addBook()
        let model = ReportModel(.budgetReport, tools: phone.tools, clock: phone.clock, when: phone.when)
        await model.load()
        #expect(model.isKnown && model.rows.isEmpty && model.nothingToDraw == "There is no budget yet. Make one under Budget in Settings.")
    }
}
