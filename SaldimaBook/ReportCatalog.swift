// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// One entry in Reports' "Standard reports" list: a named GnuCash report
/// type this app has real backing logic for, grouped the way GnuCash's own
/// Reports menu groups them (`group`) -- matching the approved redesign
/// mockup's own grouped report list
/// (`saldima-ios-redesign-mockup.html`'s Reports panel, `renderReportList`).
public struct ReportCatalogEntry: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let group: String

    public init(id: String, name: String, group: String) {
        self.id = id
        self.name = name
        self.group = group
    }
}

/// The real, backed subset of the mockup's report list -- found by the
/// mockup-fidelity audit to be missing entirely (the real `ReportsView` was
/// a single picker swapping one inline statement, not an always-visible
/// Income Statement plus this kind of list).
///
/// Deliberately **not** every report the mockup shows: its own list also
/// names a Net Worth Barchart, an Account Summary, a Transaction Report and
/// an Expense Piechart (a literal pie, not a bar). None of those has real
/// logic behind it in this app yet -- listing them here would be a
/// fabricated placeholder a tap could never actually open, so they stay a
/// tracked, honestly-reported gap instead of appearing in this catalog.
/// `expenseByCategory` and `budgetVsActual` are real (`ReportCharts`,
/// `ReportsView`'s existing chart toggle) even though they render as bars,
/// not GnuCash's pie -- named for what they actually are rather than
/// borrowing the mockup's "Piechart" name for a different chart type.
public enum ReportCatalog {
    /// GnuCash's own Reports-menu group order: Assets & Liabilities, Income
    /// & Expense, then Budget. Declared in this order so `entries` itself
    /// -- un-reordered -- already matches the menu it mirrors.
    public static let entries: [ReportCatalogEntry] = [
        ReportCatalogEntry(id: "balanceSheet", name: "Balance Sheet", group: "Assets & Liabilities"),
        ReportCatalogEntry(id: "trialBalance", name: "Trial Balance", group: "Assets & Liabilities"),
        ReportCatalogEntry(id: "incomeStatement", name: "Income Statement", group: "Income & Expense"),
        ReportCatalogEntry(id: "cashFlow", name: "Cash Flow", group: "Income & Expense"),
        ReportCatalogEntry(id: "expenseByCategory", name: "Expense by Category", group: "Income & Expense"),
        ReportCatalogEntry(id: "budgetReport", name: "Budget Report", group: "Budget"),
        ReportCatalogEntry(id: "budgetVsActual", name: "Budget vs. Actual", group: "Budget"),
    ]

    /// `entries` repackaged by `group`: each group keeps its own entries in
    /// their declared order, and the groups themselves stay in the order
    /// their first entry appears in `entries` -- GnuCash's own menu order,
    /// never re-sorted alphabetically (that would separate "Assets &
    /// Liabilities" from "Budget").
    public static func grouped() -> [(group: String, entries: [ReportCatalogEntry])] {
        var order: [String] = []
        var byGroup: [String: [ReportCatalogEntry]] = [:]
        for entry in entries {
            if byGroup[entry.group] == nil {
                order.append(entry.group)
            }
            byGroup[entry.group, default: []].append(entry)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }
}
