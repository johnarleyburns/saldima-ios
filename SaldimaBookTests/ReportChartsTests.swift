// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `ReportCharts` shapes the data behind Reports' new Swift Charts views
/// (Phase 3 of the redesign): a monthly income/expense trend, and an
/// expense-by-category breakdown capped at a fixed number of categorical
/// colors with the remainder folded into "Other" -- never a generated
/// hue per category, per the data-viz guidance a categorical palette is
/// chosen against.
@Suite("Report charts")
struct ReportChartsTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    private func money(_ text: String) -> Money {
        try! Money.parseHalfUp(text, fraction: 100)
    }

    private func split(_ account: Guid, _ amount: String) -> StoredSplit {
        StoredSplit(accountGuid: account, value: money(amount), guid: guid("f"))
    }

    private func transaction(_ date: String, _ splits: [StoredSplit]) -> StoredTransaction {
        StoredTransaction(guid: guid("e"), date: date, description: "x", splits: splits)
    }

    private let salary = Guid(String(repeating: "1", count: 32))!
    private let groceries = Guid(String(repeating: "2", count: 32))!
    private let checking = Guid(String(repeating: "3", count: 32))!

    // MARK: monthlyIncomeExpense

    @Test("sums income and expense per calendar month, oldest first")
    func monthlyTotalsSumPerMonth() {
        let transactions = [
            transaction("2026-10-05", [split(checking, "1000.00"), split(salary, "-1000.00")]),
            transaction("2026-11-03", [split(checking, "-50.00"), split(groceries, "50.00")]),
            transaction("2026-11-20", [split(checking, "1000.00"), split(salary, "-1000.00")]),
        ]
        let result = ReportCharts.monthlyIncomeExpense(
            transactions: transactions,
            incomeAccountGuids: [salary],
            expenseAccountGuids: [groceries],
            months: ["2026-10", "2026-11"]
        )
        // Sums go through `Money.add`, which reduces to lowest terms --
        // normalize the expected values the same way (this repo's
        // convention; see e.g. `CashFlowTests`).
        #expect(result.count == 2)
        #expect(result[0].month == "2026-10")
        #expect(result[0].income == money("1000.00").normalized())
        #expect(result[0].expense == .zero)
        #expect(result[1].month == "2026-11")
        #expect(result[1].income == money("1000.00").normalized())
        #expect(result[1].expense == money("50.00").normalized())
    }

    @Test("the last N calendar months, ending at a given month, are in order")
    func lastMonthsEndingAt() {
        let months = ReportCharts.lastMonths(endingAt: "2027-01-15", count: 3)
        #expect(months == ["2026-11", "2026-12", "2027-01"])
    }

    // MARK: expenseByCategory

    @Test("categories are sorted by amount descending")
    func categoriesSortedDescending() {
        let lines = [
            StatementTreeLine(id: "a", name: "Small", amount: try! Money.parseHalfUp("10.00", fraction: 100), depth: 0, isGroup: false),
            StatementTreeLine(id: "b", name: "Big", amount: try! Money.parseHalfUp("90.00", fraction: 100), depth: 0, isGroup: false),
        ]
        let result = ReportCharts.expenseByCategory(topLevelLines: lines, maxCategories: 8)
        #expect(result.map(\.name) == ["Big", "Small"])
    }

    @Test("categories beyond the cap fold into a single Other slice")
    func excessCategoriesFoldIntoOther() {
        let lines = (1...9).map { index in
            StatementTreeLine(
                id: "\(index)",
                name: "Category \(index)",
                amount: try! Money.parseHalfUp("\(index * 10).00", fraction: 100),
                depth: 0,
                isGroup: false
            )
        }
        let result = ReportCharts.expenseByCategory(topLevelLines: lines, maxCategories: 8)
        #expect(result.count == 8)
        #expect(result.last?.name == "Other")
        // 9 categories, capped at 8 slots: the top 7 stay distinct, and
        // the smallest two (10.00 and 20.00) fold into one "Other" slice.
        #expect(result.last?.amount == (try! Money.parseHalfUp("30.00", fraction: 100).normalized()))
    }

    @Test("within the cap, no Other slice is added")
    func withinCapNoOther() {
        let lines = (1...3).map { index in
            StatementTreeLine(
                id: "\(index)",
                name: "Category \(index)",
                amount: try! Money.parseHalfUp("\(index * 10).00", fraction: 100),
                depth: 0,
                isGroup: false
            )
        }
        let result = ReportCharts.expenseByCategory(topLevelLines: lines, maxCategories: 8)
        #expect(result.count == 3)
        #expect(!result.contains { $0.name == "Other" })
    }
}
