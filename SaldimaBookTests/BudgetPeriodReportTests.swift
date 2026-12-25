// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `BudgetPeriodReport` builds the mockup's "one period at a time" rows
/// (Budgeted/Actual/Difference, parent rows rolling up children, an
/// explicit over-budget flag) from one period's flat per-leaf-account
/// budgeted/actual amounts -- replacing the old `BudgetGridView`'s
/// fixed-width, every-period-at-once `Grid`, which had zero Dynamic Type
/// consideration.
@Suite("Budget period report")
struct BudgetPeriodReportTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    private func money(_ text: String) -> Money {
        try! Money.parseHalfUp(text, fraction: 100)
    }

    private func account(_ id: String, name: String, type: String, children: [Account] = []) -> Account {
        Account(
            guid: guid(id),
            name: name,
            accountType: type,
            parentGuid: nil,
            hidden: false,
            placeholder: !children.isEmpty,
            children: children
        )
    }

    @Test("an expense leaf under budget is not flagged over")
    func expenseUnderBudgetNotOver() throws {
        let gas = account("1", name: "Gas", type: "EXPENSE")
        let rows = try BudgetPeriodReport.rows(
            accounts: [gas],
            budgeted: [guid("1"): money("150.00")],
            actual: [guid("1"): money("109.35")]
        )
        #expect(rows.count == 1)
        #expect(rows[0].budgeted == money("150.00"))
        #expect(rows[0].actual == money("109.35"))
        #expect(rows[0].difference == (try Money.subtract(money("150.00"), money("109.35"))))
        #expect(!rows[0].isOverBudget)
    }

    @Test("an expense leaf over budget is flagged, with a negative difference")
    func expenseOverBudgetFlagged() throws {
        let dining = account("2", name: "Dining", type: "EXPENSE")
        let rows = try BudgetPeriodReport.rows(
            accounts: [dining],
            budgeted: [guid("2"): money("100.00")],
            actual: [guid("2"): money("143.80")]
        )
        #expect(rows[0].isOverBudget)
        #expect(rows[0].difference.num < 0)
    }

    @Test("income is never flagged over budget even when actual exceeds budgeted")
    func incomeNeverFlaggedOver() throws {
        let salary = account("3", name: "Salary", type: "INCOME")
        let rows = try BudgetPeriodReport.rows(
            accounts: [salary],
            budgeted: [guid("3"): money("6000.00")],
            actual: [guid("3"): money("6200.00")]
        )
        #expect(!rows[0].isOverBudget)
        // For income, the difference is actual minus budgeted (more
        // income than planned is a positive surprise, not a shortfall).
        #expect(rows[0].difference == (try Money.subtract(money("6200.00"), money("6000.00"))))
    }

    @Test("a parent rolls up its children's budgeted and actual amounts")
    func parentRollsUpChildren() throws {
        let gas = account("4", name: "Gas", type: "EXPENSE")
        let insurance = account("5", name: "Insurance", type: "EXPENSE")
        let auto = account("6", name: "Auto", type: "EXPENSE", children: [gas, insurance])
        let rows = try BudgetPeriodReport.rows(
            accounts: [auto],
            budgeted: [guid("4"): money("150.00"), guid("5"): money("200.00")],
            actual: [guid("4"): money("109.35"), guid("5"): money("182.63")]
        )
        let parent = try #require(rows.first { $0.accountGuid == guid("6") })
        #expect(parent.isParent)
        #expect(parent.budgeted == (try Money.add(money("150.00"), money("200.00"))))
        #expect(parent.actual == (try Money.add(money("109.35"), money("182.63"))))
    }

    @Test("a leaf with no budgeted amount and no activity is omitted")
    func unbudgetedInactiveLeafOmitted() throws {
        let unused = account("7", name: "Unused", type: "EXPENSE")
        let rows = try BudgetPeriodReport.rows(accounts: [unused], budgeted: [:], actual: [:])
        #expect(rows.isEmpty)
    }

    @Test("a leaf with real activity but no budgeted amount still appears, budgeted zero")
    func unbudgetedActiveLeafStillAppears() throws {
        let insurance = account("8", name: "Insurance", type: "EXPENSE")
        let rows = try BudgetPeriodReport.rows(accounts: [insurance], budgeted: [:], actual: [guid("8"): money("182.63")])
        #expect(rows.count == 1)
        #expect(rows[0].budgeted == .zero)
        #expect(rows[0].actual == money("182.63"))
    }

    @Test("rows preserve depth for indentation")
    func rowsPreserveDepth() throws {
        let electric = account("9", name: "Electric", type: "EXPENSE")
        let utilities = account("a", name: "Utilities", type: "EXPENSE", children: [electric])
        let rows = try BudgetPeriodReport.rows(
            accounts: [utilities],
            budgeted: [guid("9"): money("100.00")],
            actual: [guid("9"): money("112.37")]
        )
        #expect(rows.map(\.depth) == [0, 1])
    }

    // MARK: currentPeriodIndex

    @Test("the current period is the first whose range contains today")
    func currentPeriodContainsToday() {
        let periods = [
            BudgetPeriodRange(start: "2026-10-01", end: "2026-11-01"),
            BudgetPeriodRange(start: "2026-11-01", end: "2026-12-01"),
            BudgetPeriodRange(start: "2026-12-01", end: "2027-01-01"),
        ]
        #expect(BudgetPeriodReport.currentPeriodIndex(periods: periods, asOf: "2026-11-15") == 1)
    }

    @Test("today past every period falls back to the last period")
    func currentPeriodFallsBackToLast() {
        let periods = [
            BudgetPeriodRange(start: "2026-01-01", end: "2026-02-01"),
            BudgetPeriodRange(start: "2026-02-01", end: "2026-03-01"),
        ]
        #expect(BudgetPeriodReport.currentPeriodIndex(periods: periods, asOf: "2026-11-15") == 1)
    }

    @Test("no periods returns nil")
    func noPeriodsReturnsNil() {
        #expect(BudgetPeriodReport.currentPeriodIndex(periods: [], asOf: "2026-11-15") == nil)
    }

    // MARK: BudgetGridRow period accessors

    @Test("budgetedAmount is nil out of range or never set; actualAmount is zero out of range")
    func gridRowPeriodAccessors() {
        let row = BudgetGridRow(
            accountGuid: guid("b"),
            accountName: "Gas",
            budgeted: [money("150.00"), nil],
            actual: [money("109.35")]
        )
        #expect(row.budgetedAmount(periodIndex: 0) == money("150.00"))
        #expect(row.budgetedAmount(periodIndex: 1) == nil)
        #expect(row.budgetedAmount(periodIndex: 2) == nil)
        #expect(row.actualAmount(periodIndex: 0) == money("109.35"))
        #expect(row.actualAmount(periodIndex: 1) == .zero)
    }
}
