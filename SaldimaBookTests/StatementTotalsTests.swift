// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Found by the mockup-fidelity audit: a real screenshot of the Income
/// Statement showed "Net Income -$8,486.88" for Income $6,120.00 minus
/// Expenses $2,366.88, which is $3,753.12 -- matching the same book's own
/// Accounts "net income" delta line. `ReportsView.totals(from:)`
/// computed `retained` as `-(revenue + expenses)` instead of
/// `revenue - expenses`; this also fed Balance Sheet's own "Retained
/// Earnings" and "Total Equity" lines through the same `retained` field,
/// so both statements were wrong, not just Income Statement's own grand
/// total.
@Suite("Statement totals")
struct StatementTotalsTests {
    private func account(_ guid: String, _ type: String) -> Account {
        Account(
            guid: Guid(guid)!,
            name: type,
            accountType: type,
            parentGuid: nil,
            hidden: false,
            placeholder: false
        )
    }

    @Test("net income (retained) is revenue minus expenses, not their sum negated")
    func netIncomeIsRevenueMinusExpenses() throws {
        let income = account(String(repeating: "1", count: 32), "INCOME")
        let expense = account(String(repeating: "2", count: 32), "EXPENSE")
        let balances: [Guid: Money] = [
            // An income account's natural ledger balance is negative (a
            // credit); revenue shows positive by GnuCash's own reverse-
            // balance convention.
            income.guid: try Money.parse("-6120.00", fraction: 100),
            expense.guid: try Money.parse("2366.88", fraction: 100),
        ]

        let totals = statementTotals(accounts: [income, expense], balances: balances)

        #expect(try totals.revenue.formatted(fraction: 100) == "6120.00")
        #expect(try totals.expenses.formatted(fraction: 100) == "2366.88")
        #expect(try totals.retained.formatted(fraction: 100) == "3753.12")
        #expect(try totals.profit.formatted(fraction: 100) == totals.retained.formatted(fraction: 100))
    }

    @Test("expenses exceeding revenue give a real negative net income")
    func negativeNetIncome() throws {
        let income = account(String(repeating: "1", count: 32), "INCOME")
        let expense = account(String(repeating: "2", count: 32), "EXPENSE")
        let balances: [Guid: Money] = [
            income.guid: try Money.parse("-1000.00", fraction: 100),
            expense.guid: try Money.parse("1500.00", fraction: 100),
        ]

        let totals = statementTotals(accounts: [income, expense], balances: balances)

        #expect(try totals.retained.formatted(fraction: 100) == "-500.00")
    }

    @Test("rolls up assets, liabilities and equity with the credit-side sign flip")
    func assetsLiabilitiesEquity() throws {
        let asset = account(String(repeating: "1", count: 32), "BANK")
        let liability = account(String(repeating: "2", count: 32), "CREDIT")
        let equity = account(String(repeating: "3", count: 32), "EQUITY")
        let balances: [Guid: Money] = [
            asset.guid: try Money.parse("1000.00", fraction: 100),
            liability.guid: try Money.parse("-400.00", fraction: 100),
            equity.guid: try Money.parse("-600.00", fraction: 100),
        ]

        let totals = statementTotals(accounts: [asset, liability, equity], balances: balances)

        #expect(try totals.assets.formatted(fraction: 100) == "1000.00")
        #expect(try totals.liabilities.formatted(fraction: 100) == "400.00")
        #expect(try totals.equity.formatted(fraction: 100) == "600.00")
    }
}
