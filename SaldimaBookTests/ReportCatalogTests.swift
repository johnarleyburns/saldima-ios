// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `ReportCatalog` is Reports' "Standard reports" list: only the report
/// types this app has real backing logic for (see `ReportsView`'s own
/// `StatementKind` switch and `ReportCharts`), grouped and ordered the way
/// GnuCash's own Reports menu groups them. This is the one portable,
/// testable piece of the mockup-fidelity-audit's Reports fix -- the list's
/// SwiftUI rendering and navigation is View-only, same device-verification
/// carve-out as every other View-level change in this app (see
/// `AccountReconcilableTests`'s own doc comment for precedent).
@Suite("ReportCatalog")
struct ReportCatalogTests {
    @Test("groups are ordered Assets & Liabilities, then Income & Expense, then Budget -- GnuCash's own menu order")
    func groupsInGnuCashMenuOrder() {
        let groups = ReportCatalog.grouped().map(\.group)
        #expect(groups == ["Assets & Liabilities", "Income & Expense", "Budget"])
    }

    @Test("every entry has a unique id")
    func idsAreUnique() {
        let ids = ReportCatalog.entries.map(\.id)
        #expect(ids.count == Set(ids).count)
    }

    @Test("only report types this app has real backing logic for are listed -- no fabricated placeholders")
    func onlyRealReportsListed() {
        let names = Set(ReportCatalog.entries.map(\.name))
        // Real in this app (ReportsView's existing kind switch + ReportCharts).
        #expect(names.isSuperset(of: [
            "Balance Sheet", "Trial Balance", "Income Statement", "Cash Flow", "Budget Report",
        ]))
        // The approved mockup lists these too, but no real implementation
        // backs them in this app yet -- they must never appear here as
        // fabricated placeholders.
        #expect(!names.contains("Net Worth Barchart"))
        #expect(!names.contains("Account Summary"))
        #expect(!names.contains("Transaction Report"))
        #expect(!names.contains("Expense Piechart"))
    }

    @Test("grouped() repackages entries without dropping or duplicating any")
    func groupedEntriesMatchFlatList() {
        let flatCount = ReportCatalog.entries.count
        let groupedCount = ReportCatalog.grouped().reduce(0) { $0 + $1.entries.count }
        #expect(flatCount == groupedCount)
    }

    @Test("each group's entries keep their declared relative order")
    func entriesWithinGroupKeepOrder() {
        let incomeAndExpense = ReportCatalog.grouped().first { $0.group == "Income & Expense" }?.entries ?? []
        #expect(incomeAndExpense.map(\.name) == ["Income Statement", "Cash Flow", "Expense by Category"])
    }
}
