// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// One account's row in a single budget period's report: Budgeted,
/// Actual, Difference, and an explicit over-budget flag -- never color
/// alone, per the redesign's accessibility requirement. A parent
/// (`isParent`) rolls up its children's budgeted and actual amounts, the
/// same convention `AccountRollup.totals` uses for the account tree.
public struct BudgetPeriodRow: Sendable, Hashable, Identifiable {
    public let accountGuid: Guid
    public let name: String
    public let accountType: String
    public let depth: Int
    public let isParent: Bool
    public let budgeted: Money
    public let actual: Money
    /// Budgeted minus actual for an expense (positive means under
    /// budget); actual minus budgeted for income (positive means more
    /// income than planned -- never "over budget").
    public let difference: Money
    /// `true` only for a non-income account that spent more than
    /// budgeted. Income is never flagged over budget: exceeding planned
    /// income is not a problem.
    public let isOverBudget: Bool

    public var id: Guid { accountGuid }

    public init(
        accountGuid: Guid,
        name: String,
        accountType: String,
        depth: Int,
        isParent: Bool,
        budgeted: Money,
        actual: Money,
        difference: Money,
        isOverBudget: Bool
    ) {
        self.accountGuid = accountGuid
        self.name = name
        self.accountType = accountType
        self.depth = depth
        self.isParent = isParent
        self.budgeted = budgeted
        self.actual = actual
        self.difference = difference
        self.isOverBudget = isOverBudget
    }
}

extension BudgetGridRow {
    /// This period's budgeted amount, or `nil` if the period index is out
    /// of range or was simply never set for this account -- never a zero
    /// placeholder, matching `BookStore.budgetAmount`'s own convention.
    public func budgetedAmount(periodIndex: Int) -> Money? {
        budgeted.indices.contains(periodIndex) ? budgeted[periodIndex] : nil
    }

    /// This period's live actual, or `.zero` if the period index is out
    /// of range.
    public func actualAmount(periodIndex: Int) -> Money {
        actual.indices.contains(periodIndex) ? actual[periodIndex] : .zero
    }
}

/// Builds one budget period's rows for a "one period at a time" drill-in
/// screen (the mockup's replacement for the old `BudgetGridView`'s
/// fixed-width, every-period-at-once `Grid`): accounts down, this one
/// period's Budgeted/Actual/Difference across, parent rows rolling up
/// children. The underlying per-account amounts still come from
/// `BookStore.budgetGrid`/`budgetAmount`/`budgetActual` -- this is a pure
/// presentation reshaping, not a new source of truth.
public enum BudgetPeriodReport {
    /// `budgeted`/`actual` are this one period's flat, per-leaf-account
    /// amounts (e.g. one column of a `BudgetGrid`). An account (leaf or
    /// group) with no budgeted amount at all and no real activity is
    /// omitted -- an account never budgeted and never posted to shouldn't
    /// pad the report, matching GnuCash's own Budget Report.
    public static func rows(
        accounts: [Account],
        budgeted: [Guid: Money],
        actual: [Guid: Money]
    ) throws -> [BudgetPeriodRow] {
        var result: [BudgetPeriodRow] = []
        for root in accounts {
            result += try walk(root, depth: 0, budgeted: budgeted, actual: actual)
        }
        return result
    }

    private static func walk(
        _ node: Account,
        depth: Int,
        budgeted: [Guid: Money],
        actual: [Guid: Money]
    ) throws -> [BudgetPeriodRow] {
        if node.children.isEmpty {
            let hasBudget = budgeted[node.guid] != nil
            let actualValue = actual[node.guid] ?? .zero
            guard hasBudget || actualValue != .zero else { return [] }
            let budgetedValue = budgeted[node.guid] ?? .zero
            return [try makeRow(node, depth: depth, isParent: false, budgeted: budgetedValue, actual: actualValue)]
        }

        var childRows: [BudgetPeriodRow] = []
        var totalBudgeted = Money.zero
        var totalActual = Money.zero
        for child in node.children {
            let subtree = try walk(child, depth: depth + 1, budgeted: budgeted, actual: actual)
            guard let childRoot = subtree.first else { continue }
            totalBudgeted = try Money.add(totalBudgeted, childRoot.budgeted)
            totalActual = try Money.add(totalActual, childRoot.actual)
            childRows += subtree
        }
        guard !childRows.isEmpty else { return [] }
        let parentRow = try makeRow(node, depth: depth, isParent: true, budgeted: totalBudgeted, actual: totalActual)
        return [parentRow] + childRows
    }

    private static func makeRow(
        _ node: Account,
        depth: Int,
        isParent: Bool,
        budgeted: Money,
        actual: Money
    ) throws -> BudgetPeriodRow {
        let isIncome = node.accountType == "INCOME"
        let difference = isIncome
            ? try Money.subtract(actual, budgeted)
            : try Money.subtract(budgeted, actual)
        let isOverBudget = !isIncome && difference.num < 0
        return BudgetPeriodRow(
            accountGuid: node.guid,
            name: node.name,
            accountType: node.accountType,
            depth: depth,
            isParent: isParent,
            budgeted: budgeted,
            actual: actual,
            difference: difference,
            isOverBudget: isOverBudget
        )
    }

    /// The period whose `[start, end)` range contains `asOf`; if `asOf`
    /// is before every period it's the first, and if it's at or past
    /// every period's end it's the last -- so a drill-in screen always has
    /// a sensible period to open on. `nil` only when there are no periods.
    public static func currentPeriodIndex(periods: [BudgetPeriodRange], asOf: String) -> Int? {
        guard !periods.isEmpty else { return nil }
        if let index = periods.firstIndex(where: { asOf >= $0.start && asOf < $0.end }) {
            return index
        }
        if let first = periods.first, asOf < first.start {
            return 0
        }
        return periods.count - 1
    }
}
