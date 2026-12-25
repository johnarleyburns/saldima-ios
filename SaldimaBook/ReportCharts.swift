// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// One calendar month's income and expense totals, for Reports' monthly
/// trend chart (an addition alongside the existing text statements, never
/// a replacement for them).
public struct MonthlyIncomeExpense: Sendable, Hashable, Identifiable {
    /// `yyyy-MM`.
    public let month: String
    public let income: Money
    public let expense: Money
    public var id: String { month }

    public init(month: String, income: Money, expense: Money) {
        self.month = month
        self.income = income
        self.expense = expense
    }
}

/// One expense category's share for the expense-by-category chart, after
/// folding any category beyond the categorical palette's cap into a
/// single "Other" slice -- a 9th series is never a generated hue.
public struct ExpenseCategoryShare: Sendable, Hashable, Identifiable {
    public let name: String
    public let amount: Money
    public var id: String { name }

    public init(name: String, amount: Money) {
        self.name = name
        self.amount = amount
    }
}

/// Pure data shaping for Reports' Swift Charts views. No chart library
/// type appears here -- this only groups/sorts/caps `Money` figures, so
/// it is exercised by a desktop- and device-free test suite the same way
/// every other report calculation in this module is.
public enum ReportCharts {
    /// One income/expense total per month in `months` (each `yyyy-MM`,
    /// typically built with `lastMonths(endingAt:count:)`), summing every
    /// split whose transaction falls in that month against the given
    /// account sets. Income is reported positive (its raw balance is
    /// negative-normal; see `AccountRollup.isCreditNormal`), expense
    /// positive as well, so both chart as plain positive bars.
    public static func monthlyIncomeExpense(
        transactions: [StoredTransaction],
        incomeAccountGuids: Set<Guid>,
        expenseAccountGuids: Set<Guid>,
        months: [String]
    ) -> [MonthlyIncomeExpense] {
        var incomeByMonth: [String: Money] = [:]
        var expenseByMonth: [String: Money] = [:]
        for transaction in transactions {
            let month = String(transaction.date.prefix(7))
            guard months.contains(month) else { continue }
            for split in transaction.splits {
                if incomeAccountGuids.contains(split.accountGuid) {
                    let running = incomeByMonth[month] ?? .zero
                    incomeByMonth[month] = (try? Money.add(running, split.value.negated())) ?? running
                } else if expenseAccountGuids.contains(split.accountGuid) {
                    let running = expenseByMonth[month] ?? .zero
                    expenseByMonth[month] = (try? Money.add(running, split.value)) ?? running
                }
            }
        }
        return months.map { month in
            MonthlyIncomeExpense(
                month: month,
                income: incomeByMonth[month] ?? .zero,
                expense: expenseByMonth[month] ?? .zero
            )
        }
    }

    /// The `count` calendar months up to and including `endingAt`'s own
    /// month (`yyyy-MM-dd`), oldest first, with no `Foundation` calendar
    /// round trip needed since month arithmetic on a `yyyy-MM` string is
    /// exact.
    public static func lastMonths(endingAt: String, count: Int) -> [String] {
        guard count > 0, endingAt.count >= 7 else { return [] }
        guard var year = Int(endingAt.prefix(4)),
              var month = Int(endingAt.dropFirst(5).prefix(2))
        else {
            return []
        }
        var months: [String] = []
        for _ in 0..<count {
            months.append(String(format2: year, month: month))
            month -= 1
            if month < 1 {
                month = 12
                year -= 1
            }
        }
        return months.reversed()
    }

    /// `topLevelLines` (the depth-0 category lines of an expense
    /// `StatementTree`) sorted by amount descending, capped at
    /// `maxCategories` -- a 9th-and-beyond category is never a generated
    /// hue; it folds into one "Other" slice with the remaining
    /// categories' combined amount, per the data-viz categorical-palette
    /// cap this chart's colors are chosen against.
    public static func expenseByCategory(
        topLevelLines: [StatementTreeLine],
        maxCategories: Int
    ) -> [ExpenseCategoryShare] {
        let sorted = topLevelLines.sorted { $0.amount.num > $1.amount.num }
        guard sorted.count > maxCategories, maxCategories > 0 else {
            return sorted.map { ExpenseCategoryShare(name: $0.name, amount: $0.amount) }
        }
        let kept = sorted.prefix(maxCategories - 1)
        let folded = sorted.suffix(from: maxCategories - 1)
        let otherTotal = folded.reduce(Money.zero) { sum, line in
            (try? Money.add(sum, line.amount)) ?? sum
        }
        return kept.map { ExpenseCategoryShare(name: $0.name, amount: $0.amount) }
            + [ExpenseCategoryShare(name: "Other", amount: otherTotal)]
    }
}

private extension String {
    /// `yyyy-MM`, zero-padded.
    init(format2 year: Int, month: Int) {
        let monthText = month < 10 ? "0\(month)" : "\(month)"
        self = "\(year)-\(monthText)"
    }
}
