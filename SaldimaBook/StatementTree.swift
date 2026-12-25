// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// One line of a printed, hierarchical financial statement: either a plain
/// leaf figure, or a group's own subtotal (`isGroup`) immediately followed
/// by its children one `depth` deeper -- matching desktop GnuCash's own
/// Income Statement HTML report, which groups e.g. "Auto" with its "Gas"/
/// "Insurance" children under a subtotal rather than listing every
/// account flat at one indent level.
public struct StatementTreeLine: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let amount: Money
    public let depth: Int
    public let isGroup: Bool

    public init(id: String, name: String, amount: Money, depth: Int, isGroup: Bool) {
        self.id = id
        self.name = name
        self.amount = amount
        self.depth = depth
        self.isGroup = isGroup
    }
}

/// Builds the indented lines a printed statement section (Revenue,
/// Expenses, Assets, Liabilities, Equity, ...) needs from a real account
/// subtree, rather than a flat, alphabetical dump of every account whose
/// own type matches a filter (the bug this replaces in `ReportsView`).
public enum StatementTree {
    /// `roots` is normally one or more top-level accounts of the section's
    /// own type (e.g. the book's "Expenses" root). `negate` flips every
    /// line's sign -- pass `true` for a credit-normal section (Income,
    /// Liabilities, Equity) whose raw balance is negative-normal, so the
    /// printed statement reads positive, matching `AccountRollup
    /// .isCreditNormal`'s convention.
    ///
    /// An account (leaf or group) whose own rolled-up total is zero is
    /// omitted entirely -- an unused category shouldn't pad a printed
    /// statement with a blank line, matching GnuCash's own report.
    public static func lines(
        _ roots: [Account],
        balances: [Guid: Money],
        negate: Bool
    ) throws -> [StatementTreeLine] {
        let totals = try AccountRollup.totals(roots, balances: balances)
        var result: [StatementTreeLine] = []
        func walk(_ nodes: [Account], depth: Int) {
            for node in nodes {
                let raw = totals[node.guid] ?? .zero
                guard raw != .zero else { continue }
                let amount = negate ? raw.negated() : raw
                result.append(
                    StatementTreeLine(
                        id: node.guid.rawValue,
                        name: node.name,
                        amount: amount,
                        depth: depth,
                        isGroup: !node.children.isEmpty
                    )
                )
                walk(node.children, depth: depth + 1)
            }
        }
        walk(roots, depth: 0)
        return result
    }

    /// GnuCash's own Income Statement header phrasing: "For Period
    /// Covering MM/DD/YYYY to MM/DD/YYYY". `from`/`to` are `yyyy-MM-dd`.
    public static func periodCoveringLine(from: String, to: String) -> String {
        "For Period Covering \(mmddyyyy(from)) to \(mmddyyyy(to))"
    }

    /// `yyyy-MM-dd` -> `MM/DD/YYYY`, with no `Foundation` `DateFormatter`
    /// round trip needed since the input is already a well-formed ISO day.
    private static func mmddyyyy(_ isoDay: String) -> String {
        guard isoDay.count >= 10 else { return isoDay }
        let year = isoDay.prefix(4)
        let month = isoDay.dropFirst(5).prefix(2)
        let day = isoDay.dropFirst(8).prefix(2)
        return "\(month)/\(day)/\(year)"
    }
}
