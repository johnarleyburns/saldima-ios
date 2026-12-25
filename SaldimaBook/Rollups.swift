// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

extension AccountType {
    /// Desktop GnuCash's default "Reverse Balanced Accounts: Credit
    /// accounts" preference: a credit-normal type's raw balance (negative
    /// when the account holds a real, growing credit balance, in the
    /// debit-positive split convention every account uses uniformly)
    /// displays negated, so a real liability/payable/income/equity
    /// balance reads positive instead of negative.
    public static func isCreditNormal(forRawValue rawValue: String) -> Bool {
        Self(rawValue: rawValue)?.isCreditNormal ?? false
    }

    /// `true` for Liability, Credit, Payable, Income and Equity; `false`
    /// for every debit-normal type (Asset, Bank, Cash, Receivable,
    /// Expense).
    public var isCreditNormal: Bool {
        switch self {
        case .liability, .credit, .payable, .income, .equity:
            true
        case .asset, .bank, .cash, .receivable, .expense:
            false
        }
    }
}

/// Assets minus what is owed, both read from already-displayed (sign-
/// corrected) totals -- see `AccountRollup.displayTotals`.
public struct NetWorthTotals: Sendable, Hashable {
    public let assets: Money
    /// Positive when there is a balance owed, per GnuCash's default
    /// reverse-balance display convention.
    public let liabilities: Money
    public let netAssets: Money

    public init(assets: Money, liabilities: Money, netAssets: Money) {
        self.assets = assets
        self.liabilities = liabilities
        self.netAssets = netAssets
    }
}

public enum AccountRollup {
    /// GnuCash shows a parent's balance as its own balance plus every
    /// descendant, and leaves as their own balance. This returns both, in
    /// the raw (debit-positive) split convention -- never sign-corrected
    /// for display. See `displayTotals` for the value an account tree or
    /// net-worth card should actually show.
    public static func totals(
        _ accounts: [Account],
        balances: [Guid: Money]
    ) throws -> [Guid: Money] {
        var totals: [Guid: Money] = [:]
        func walk(_ node: Account) throws -> Money {
            var total = balances[node.guid] ?? .zero
            for child in node.children {
                total = try Money.add(total, walk(child))
            }
            totals[node.guid] = total
            return total
        }
        for root in accounts {
            _ = try walk(root)
        }
        return totals
    }

    /// `totals`, with each account's own rolled-up figure negated when its
    /// own type is credit-normal (`AccountType.isCreditNormal`) -- the
    /// value the account tree and net-worth card should display, matching
    /// GnuCash's default reverse-balance preference. A credit-normal
    /// parent's children share its sign convention (a liability subtree
    /// is never mixed with an asset child), so rolling up the raw totals
    /// first and negating once per node, rather than negating every leaf
    /// before summing, gives the same, correct result.
    public static func displayTotals(
        _ accounts: [Account],
        balances: [Guid: Money]
    ) throws -> [Guid: Money] {
        let raw = try totals(accounts, balances: balances)
        var result: [Guid: Money] = [:]
        func walk(_ nodes: [Account]) {
            for node in nodes {
                let value = raw[node.guid] ?? .zero
                result[node.guid] = AccountType.isCreditNormal(forRawValue: node.accountType) ? value.negated() : value
                walk(node.children)
            }
        }
        walk(accounts)
        return result
    }

    /// Assets (debit-normal: Asset/Bank/Cash/Receivable) minus liabilities
    /// (credit-normal: Liability/Credit/Payable), both summed from raw
    /// balances across the whole tree. `liabilities` in the result is
    /// already displayed positive (see `NetWorthTotals`), so `netAssets`
    /// is a plain subtraction of what is owned minus what is owed --
    /// unaffected by, e.g., a loan that increases both an asset and a
    /// liability by the same amount.
    public static func netWorth(
        _ accounts: [Account],
        balances: [Guid: Money]
    ) throws -> NetWorthTotals {
        var assets = Money.zero
        var liabilitiesRaw = Money.zero
        func walk(_ nodes: [Account]) throws {
            for node in nodes {
                let balance = balances[node.guid] ?? .zero
                switch node.accountType {
                case "ASSET", "BANK", "CASH", "RECEIVABLE":
                    assets = try Money.add(assets, balance)
                case "LIABILITY", "CREDIT", "PAYABLE":
                    liabilitiesRaw = try Money.add(liabilitiesRaw, balance)
                default:
                    break
                }
                try walk(node.children)
            }
        }
        try walk(accounts)
        let liabilities = liabilitiesRaw.negated()
        let netAssets = try Money.subtract(assets, liabilities)
        return NetWorthTotals(assets: assets, liabilities: liabilities, netAssets: netAssets)
    }
}
