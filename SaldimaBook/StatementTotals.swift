// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// The rollup a Balance Sheet, Income Statement and Trial Balance all
/// share: assets/liabilities/equity for the Balance Sheet, revenue/
/// expenses/retained (GnuCash's own "Net Income" grand total) for the
/// Income Statement, and debits/credits for the Trial Balance.
public struct StatementTotals: Sendable, Equatable {
    public var debits = Money.zero
    public var credits = Money.zero
    public var assets = Money.zero
    public var liabilities = Money.zero
    public var equity = Money.zero
    public var revenue = Money.zero
    public var expenses = Money.zero
    /// Net income: revenue minus expenses. Also the Balance Sheet's own
    /// "Retained Earnings" line, which folds straight into Total Equity
    /// there -- so a sign error here corrupts both statements, not only
    /// the Income Statement's own grand total.
    public var retained = Money.zero
    /// Always equal to `retained`; the Income Statement's own name for
    /// the same figure.
    public var profit = Money.zero

    public init() {}
}

/// Rolls up every account's balance (by type, from `balances`, keyed by
/// guid) into `StatementTotals`. Liability, equity and income accounts
/// are credit-normal (their natural ledger balance is negative), so
/// `revenue`/`liabilities`/`equity` all sign-flip to show positive --
/// GnuCash's own default "Reverse Balanced Accounts: Credit accounts"
/// display convention, matching `AccountRollup.displayTotals`.
public func statementTotals(accounts: [Account], balances: [Guid: Money]) -> StatementTotals {
    var result = StatementTotals()
    for account in accounts {
        let balance = balances[account.guid] ?? .zero
        switch account.accountType {
        case "ASSET", "BANK", "CASH", "RECEIVABLE":
            result.assets = (try? Money.add(result.assets, balance)) ?? result.assets
        case "LIABILITY", "CREDIT", "PAYABLE":
            result.liabilities = (try? Money.add(result.liabilities, balance)) ?? result.liabilities
        case "EQUITY":
            result.equity = (try? Money.add(result.equity, balance)) ?? result.equity
        case "INCOME":
            result.revenue = (try? Money.add(result.revenue, balance.negated())) ?? result.revenue
        case "EXPENSE":
            result.expenses = (try? Money.add(result.expenses, balance)) ?? result.expenses
        default:
            break
        }
        if balance.num > 0 {
            result.debits = (try? Money.add(result.debits, balance)) ?? result.debits
        } else if balance.num < 0 {
            result.credits = (try? Money.add(result.credits, balance.negated())) ?? result.credits
        }
    }
    result.liabilities = result.liabilities.negated()
    result.equity = result.equity.negated()
    // Net income is revenue minus expenses -- not their sum negated,
    // which is the bug the mockup-fidelity audit's real screenshots
    // caught (a real book's $6,120.00 revenue and $2,366.88 expenses
    // rendered as "Net Income -$8,486.88" instead of $3,753.12).
    result.retained = (try? Money.subtract(result.revenue, result.expenses)) ?? .zero
    result.profit = result.retained
    return result
}
