// SPDX-License-Identifier: AGPL-3.0-only
import Charts
import Foundation
import SwiftUI

import SaldimaCore

/// Desktop GnuCash's own report option: a balance sheet and trial balance
/// are always a snapshot "as of" one date; a profit & loss statement is
/// always a range of activity, never a single-date snapshot.
private enum ReportPeriodPreset: String, CaseIterable, Identifiable {
    case allTime = "All time"
    case thisMonth = "This month"
    case thisQuarter = "This quarter"
    case thisYear = "This year"
    case custom = "Custom"

    var id: String { rawValue }
}

/// The report types this screen can actually render. `ReportCatalog`
/// (SaldimaCore) is the portable, tested list of which of these -- plus
/// which chart variant -- are real enough to appear in the "Standard
/// reports" list; this enum is the View-only mechanics behind each one.
/// `hasChart` keeps the Chart/Statement toggle from appearing where there
/// is nothing to toggle to, rather than faking an empty chart.
private enum StatementKind: String, CaseIterable, Identifiable {
    case balanceSheet = "Balance Sheet"
    case incomeStatement = "Income Statement"
    case cashFlow = "Cash Flow"
    case trialBalance = "Trial Balance"
    case budgetReport = "Budget Report"

    var id: String { rawValue }

    var hasChart: Bool {
        self == .incomeStatement || self == .budgetReport
    }
}

private enum ReportOrChart: String, CaseIterable, Identifiable {
    case statement = "Statement"
    case chart = "Chart"
    var id: String { rawValue }
}

/// Maps a `ReportCatalog` entry's portable `id` onto this screen's own
/// `StatementKind` plus which side of its Chart/Statement toggle to open
/// on -- `expenseByCategory` and `budgetVsActual` are not separate
/// statements, they are `incomeStatement`/`budgetReport`'s existing chart
/// view, opened directly instead of behind an extra tap.
private func statementDestination(for entry: ReportCatalogEntry) -> (kind: StatementKind, initialView: ReportOrChart) {
    switch entry.id {
    case "balanceSheet": (.balanceSheet, .statement)
    case "trialBalance": (.trialBalance, .statement)
    case "incomeStatement": (.incomeStatement, .statement)
    case "cashFlow": (.cashFlow, .statement)
    case "expenseByCategory": (.incomeStatement, .chart)
    case "budgetReport": (.budgetReport, .statement)
    case "budgetVsActual": (.budgetReport, .chart)
    default: (.incomeStatement, .statement)
    }
}

/// A plain SF Symbol per `ReportCatalog` entry for the "Standard reports"
/// list -- cosmetic only, named for what each report actually is (a bar
/// chart for `expenseByCategory`/`budgetVsActual`, never the mockup's own
/// pie icon, since the real chart behind it is a bar chart, not a pie).
private func statementIcon(for entry: ReportCatalogEntry) -> String {
    switch entry.id {
    case "balanceSheet": "doc.text"
    case "trialBalance": "list.bullet.rectangle"
    case "incomeStatement": "doc.plaintext"
    case "cashFlow": "arrow.left.arrow.right"
    case "expenseByCategory": "chart.bar"
    case "budgetReport": "tablecells"
    case "budgetVsActual": "chart.bar.xaxis"
    default: "doc.text"
    }
}

/// One line of a printed financial statement: a label and a right-aligned,
/// monospaced amount, with an indent level and an optional top rule and
/// bold weight for subtotals/grand totals. `muted` dims the amount for a
/// group's own subtotal line (it holds no direct postings of its own --
/// matching the approved mockup's `.val.sub` treatment), distinct from
/// `emphasized`'s bold weight for a genuine running total.
private struct StatementLine: View {
    let label: String
    let amount: String
    var indent: CGFloat = 0
    var emphasized = false
    var muted = false
    var topRule = false

    var body: some View {
        VStack(spacing: 4) {
            if topRule {
                Divider()
            }
            HStack {
                Text(label)
                    .padding(.leading, indent)
                    .fontWeight(emphasized ? .semibold : .regular)
                Spacer()
                Text(amount)
                    .font(.saldimaAmount)
                    .fontWeight(emphasized ? .semibold : .regular)
                    .foregroundStyle(muted ? .secondary : .primary)
            }
        }
    }
}

private struct StatementSectionHeader: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.saldimaCaption.bold())
            .foregroundStyle(.secondary)
    }
}

/// The title block every printed financial statement opens with: the book
/// name, the statement's own title, and either "As of <date>" or GnuCash's
/// own "For Period Covering <from> to <to>" phrasing.
private struct StatementHeader: View {
    let bookName: String
    let title: String
    let periodLine: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(bookName)
                .font(.saldimaCaption)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.saldimaTitle)
            Text(periodLine)
                .font(.saldimaCaption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A printed-style statement is a document, not a scrollable list of
/// rows -- replaces the old `List`/`Section` container (a static report
/// forced into a list) with a plain card any statement's lines sit
/// inside, matching the approved mockup's `.card`/`.rpt`.
private struct StatementCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        SaldimaCard {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                content
            }
        }
    }
}

/// A `.section-label`-style heading above a card, matching the approved
/// mockup's "Income Statement" / "Standard reports" labels on the Reports
/// screen.
private struct ReportSectionLabel: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.saldimaCaption.bold())
            .foregroundStyle(.secondary)
    }
}

struct ReportsView: View {
    let session: BookSession

    var body: some View {
        NavigationStack {
            Group {
                if !session.isOpen || session.accounts.isEmpty {
                    ContentUnavailableView(
                        "No book open",
                        systemImage: "chart.bar",
                        description: Text("Open a book to see its reports.")
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.l) {
                            trendChartCard

                            VStack(alignment: .leading, spacing: Spacing.s) {
                                ReportSectionLabel(title: "Income Statement")
                                StatementScreen(session: session, kind: .incomeStatement)
                            }

                            VStack(alignment: .leading, spacing: Spacing.s) {
                                ReportSectionLabel(title: "Standard reports")
                                standardReportsList
                            }
                        }
                        .padding(Spacing.m)
                    }
                }
            }
            .navigationTitle("Reports")
        }
    }

    // MARK: Standard reports list

    /// GnuCash's own report-menu list, grouped and ordered by
    /// `ReportCatalog` -- only report types this app has real backing
    /// logic for (see that type's own doc comment for which mockup report
    /// types are an honest, separate gap instead of a fabricated row
    /// here). Each row pushes a `StatementScreen` for its own report,
    /// under this screen's `NavigationStack`, matching the approved
    /// mockup's own back-button-under-Accounts navigation.
    private var standardReportsList: some View {
        SaldimaCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(ReportCatalog.entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Divider()
                    }
                    NavigationLink {
                        let destination = statementDestination(for: entry)
                        ScrollView {
                            StatementScreen(session: session, kind: destination.kind, initialView: destination.initialView)
                                .padding(Spacing.m)
                        }
                        .navigationTitle(entry.name)
                    } label: {
                        standardReportRow(entry)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func standardReportRow(_ entry: ReportCatalogEntry) -> some View {
        SaldimaRow(
            title: entry.name,
            subtitle: entry.group,
            leading: {
                Image(systemName: statementIcon(for: entry))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
            },
            trailing: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        )
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .contentShape(Rectangle())
        .accessibilityIdentifier("reports.standard.\(entry.id)")
    }

    // MARK: - Trend chart (always visible, above every text statement)

    /// The monthly income/expense trend -- always visible, with its own
    /// Chart/Table toggle, matching the approved mockup's own always-on
    /// chart card above the Income Statement and the "Standard reports"
    /// list.
    @ViewBuilder
    private var trendChartCard: some View {
        SaldimaCard {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Income/Expense Chart")
                    .font(.saldimaTitle)
                Text("Monthly totals \u{00b7} last 6 months")
                    .font(.saldimaCaption)
                    .foregroundStyle(.secondary)
                if monthlyTotals.allSatisfy({ $0.income == .zero && $0.expense == .zero }) {
                    Text("No activity in the last 6 months.")
                        .font(.saldimaCaption)
                        .foregroundStyle(.secondary)
                } else {
                    Chart(monthlyTotals) { month in
                        BarMark(
                            x: .value("Month", month.month),
                            y: .value("Amount", month.income.doubleValue),
                            width: .ratio(0.38)
                        )
                        .position(by: .value("Series", "Income"))
                        .foregroundStyle(by: .value("Series", "Income"))
                        .cornerRadius(4)
                        BarMark(
                            x: .value("Month", month.month),
                            y: .value("Amount", month.expense.doubleValue),
                            width: .ratio(0.38)
                        )
                        .position(by: .value("Series", "Expense"))
                        .foregroundStyle(by: .value("Series", "Expense"))
                        .cornerRadius(4)
                    }
                    .chartForegroundStyleScale(["Income": ChartPalette.income, "Expense": ChartPalette.expense])
                    .chartLegend(position: .top, alignment: .leading)
                    .frame(height: 180)
                    .accessibilityLabel("Income and expense by month, last six months")
                }
            }
        }
    }

    private var monthlyTotals: [MonthlyIncomeExpense] {
        let months = ReportCharts.lastMonths(endingAt: Self.isoDay(Date()), count: 6)
        let incomeGuids = Set(flat.filter { $0.accountType == "INCOME" }.map(\.guid))
        let expenseGuids = Set(flat.filter { $0.accountType == "EXPENSE" }.map(\.guid))
        return ReportCharts.monthlyIncomeExpense(
            transactions: session.transactions,
            incomeAccountGuids: incomeGuids,
            expenseAccountGuids: expenseGuids,
            months: months
        )
    }

    private var flat: [Account] {
        func walk(_ nodes: [Account]) -> [Account] {
            nodes.flatMap { [$0] + walk($0.children) }
        }
        return walk(session.accounts)
    }

    private static func isoDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// One report's full render: period controls (where the report has a
/// period), the Chart/Statement toggle (where it has a chart), and the
/// statement or chart itself. `kind` is fixed for the lifetime of one
/// instance -- there is no in-screen picker to switch it anymore; a
/// different `kind` means a different `StatementScreen` instance, either
/// the always-visible Income Statement on `ReportsView` itself, or a fresh
/// push from the "Standard reports" list, each with its own period/chart
/// state.
private struct StatementScreen: View {
    let session: BookSession
    let kind: StatementKind

    @State private var view: ReportOrChart
    @State private var asOf = Date()
    @State private var preset: ReportPeriodPreset = .allTime
    @State private var customFrom = Date()
    @State private var customTo = Date()
    @State private var budgetGrid: BudgetGrid?

    init(session: BookSession, kind: StatementKind, initialView: ReportOrChart = .statement) {
        self.session = session
        self.kind = kind
        _view = State(initialValue: initialView)
    }

    private struct Row: Identifiable {
        let name: String
        let value: Money
        let type: String
        var id: String { name + type }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            if kind != .budgetReport {
                periodControls
            }
            if kind.hasChart {
                Picker("View", selection: $view) {
                    ForEach(ReportOrChart.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("reports.view")
            }
            StatementCard {
                statement
            }
        }
        .task(id: kind) { await loadBudgetGridIfNeeded() }
    }

    // MARK: Period controls

    private var periodControls: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if kind == .balanceSheet || kind == .trialBalance {
                DatePicker("As of", selection: $asOf, displayedComponents: .date)
            } else {
                Picker("Range", selection: $preset) {
                    ForEach(ReportPeriodPreset.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.menu)
                if preset == .custom {
                    DatePicker("From", selection: $customFrom, displayedComponents: .date)
                    DatePicker("To", selection: $customTo, displayedComponents: .date)
                }
            }
        }
    }

    @ViewBuilder
    private var statement: some View {
        switch kind {
        case .balanceSheet:
            balanceSheet
        case .incomeStatement:
            if view == .chart {
                expenseByCategoryChart
            } else {
                incomeStatement
            }
        case .cashFlow:
            cashFlow
        case .trialBalance:
            trialBalance
        case .budgetReport:
            if view == .chart {
                budgetVsActualChart
            } else {
                budgetReport
            }
        }
    }

    // MARK: - Balance sheet

    @ViewBuilder
    private var balanceSheet: some View {
        let balances = asOfBalances
        let totals = asOfTotals
        let retainedEarnings = (try? Money.add(totals.equity, totals.retained)) ?? totals.equity
        let totalLiabilitiesAndEquity = (try? Money.add(totals.liabilities, retainedEarnings)) ?? totals.liabilities

        StatementHeader(
            bookName: session.bookName,
            title: "Balance Sheet",
            periodLine: "As of \(Self.isoDay(asOf))"
        )
        StatementSectionHeader(title: "Assets")
        statementLines(roots: topLevel(types: ["ASSET", "BANK", "CASH", "RECEIVABLE"]), balances: balances, negate: false)
        StatementLine(label: "Total Assets", amount: session.formatted(totals.assets), emphasized: true, topRule: true)

        StatementSectionHeader(title: "Liabilities")
        statementLines(roots: topLevel(types: ["LIABILITY", "CREDIT", "PAYABLE"]), balances: balances, negate: true)
        StatementLine(label: "Total Liabilities", amount: session.formatted(totals.liabilities), emphasized: true, topRule: true)

        StatementSectionHeader(title: "Equity")
        statementLines(roots: topLevel(types: ["EQUITY"]), balances: balances, negate: true)
        StatementLine(label: "Retained Earnings", amount: session.formatted(totals.retained), indent: Spacing.l)
        StatementLine(label: "Total Equity", amount: session.formatted(retainedEarnings), emphasized: true, topRule: true)

        StatementLine(
            label: "Total Liabilities & Equity",
            amount: session.formatted(totalLiabilitiesAndEquity),
            emphasized: true,
            topRule: true
        )
    }

    // MARK: - Income statement

    @ViewBuilder
    private var incomeStatement: some View {
        let balances = periodBalances
        let totals = periodTotals

        StatementHeader(
            bookName: session.bookName,
            title: "Income Statement",
            periodLine: periodCoveringLine
        )
        StatementSectionHeader(title: "Income")
        statementLines(roots: topLevel(types: ["INCOME"]), balances: balances, negate: true)
        StatementLine(label: "Total Income", amount: session.formatted(totals.revenue), emphasized: true, topRule: true)

        StatementSectionHeader(title: "Expenses")
        statementLines(roots: topLevel(types: ["EXPENSE"]), balances: balances, negate: false)
        StatementLine(label: "Total Expenses", amount: session.formatted(totals.expenses), emphasized: true, topRule: true)

        StatementLine(label: "Net Income", amount: session.formatted(totals.profit), emphasized: true, topRule: true)
    }

    /// Hierarchical, indented lines for one statement section, built from
    /// the real account tree (`StatementTree`) rather than a flat,
    /// alphabetical dump of every account whose own type matches a
    /// filter -- a group (an account with children) shows its own
    /// subtotal muted, immediately followed by its children one indent
    /// level deeper, matching GnuCash's own Income Statement HTML report.
    @ViewBuilder
    private func statementLines(roots: [Account], balances: [Guid: Money], negate: Bool) -> some View {
        let lines = (try? StatementTree.lines(roots, balances: balances, negate: negate)) ?? []
        if lines.isEmpty {
            StatementLine(label: "None", amount: "", indent: Spacing.l)
        }
        ForEach(lines) { line in
            StatementLine(
                label: line.name,
                amount: session.formatted(line.amount),
                indent: Spacing.l + CGFloat(line.depth) * Spacing.l,
                muted: line.isGroup
            )
        }
    }

    private func topLevel(types: Set<String>) -> [Account] {
        session.accounts.filter { types.contains($0.accountType) }
    }

    // MARK: - Cash flow

    @ViewBuilder
    private var cashFlow: some View {
        let cashGuids = Set(flat.filter { $0.accountType == "BANK" || $0.accountType == "CASH" }.map(\.guid))
        let names = Dictionary(uniqueKeysWithValues: flat.map { ($0.guid, $0.name) })
        let range = periodRange
        let statement = cashFlowStatement(
            transactions: session.transactions,
            cashAccountGuids: cashGuids,
            accountNames: names,
            from: range.from,
            to: range.to
        )
        // No lower bound means "since the book began" -- by definition the
        // cash accounts started at zero, so there is no real prior balance
        // to look up.
        let beginningCash = range.from.map {
            cashTotal(in: balances(to: Self.dayBefore($0)), accounts: cashGuids)
        } ?? Money.zero
        let endingCash = cashTotal(in: balances(to: range.to), accounts: cashGuids)

        StatementHeader(
            bookName: session.bookName,
            title: "Statement of Cash Flows",
            periodLine: periodLine
        )
        StatementLine(label: "Cash at beginning of period", amount: session.formatted(beginningCash))

        StatementSectionHeader(title: "Cash inflows")
        if statement.inflows.isEmpty {
            StatementLine(label: "None", amount: "", indent: Spacing.l)
        }
        ForEach(statement.inflows) { line in
            StatementLine(label: line.category, amount: session.formatted(line.amount), indent: Spacing.l)
        }

        StatementSectionHeader(title: "Cash outflows")
        if statement.outflows.isEmpty {
            StatementLine(label: "None", amount: "", indent: Spacing.l)
        }
        ForEach(statement.outflows) { line in
            StatementLine(label: line.category, amount: session.formatted(line.amount), indent: Spacing.l)
        }

        StatementLine(
            label: "Net Change in Cash",
            amount: session.formatted(statement.netCashFlow),
            emphasized: true,
            topRule: true
        )
        StatementLine(label: "Cash at end of period", amount: session.formatted(endingCash), emphasized: true)
    }

    // MARK: - Trial balance

    @ViewBuilder
    private var trialBalance: some View {
        StatementHeader(
            bookName: session.bookName,
            title: "Trial Balance",
            periodLine: "As of \(Self.isoDay(asOf))"
        )
        ForEach(rows) { row in
            HStack {
                Text(row.name)
                Text(AccountType.displayName(forRawValue: row.type))
                    .font(.saldimaCaption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accountColor(row.type).opacity(0.16), in: Capsule())
                    .foregroundStyle(accountColor(row.type))
                Spacer()
                Text(session.formatted(row.value))
                    .font(.saldimaAmount)
            }
        }
        StatementLine(label: "Total Debits", amount: session.formatted(asOfTotals.debits), topRule: true)
        StatementLine(label: "Total Credits", amount: session.formatted(asOfTotals.credits))
        StatementLine(
            label: "Status",
            amount: asOfTotals.debits == asOfTotals.credits ? "Balanced" : "Out of balance",
            emphasized: true
        )
    }

    // MARK: - Budget report

    @ViewBuilder
    private var budgetReport: some View {
        if session.budgets.isEmpty {
            ContentUnavailableView(
                "No budgets",
                systemImage: "tablecells",
                description: Text("Create a budget on the Budgets tab to see a Budget Report here.")
            )
        } else if let budgetGrid, let periodIndex = currentPeriodIndex {
            StatementHeader(
                bookName: session.bookName,
                title: "Budget Report",
                periodLine: "\(currentBudgetName) \u{00b7} period \(periodIndex + 1) of \(budgetGrid.periods.count)"
            )
            ForEach(budgetPeriodRows) { row in
                budgetReportLine(row)
            }
        } else {
            ProgressView()
        }
    }

    private func budgetReportLine(_ row: BudgetPeriodRow) -> some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: 4) {
                Text(row.name)
                    .fontWeight(row.isParent ? .semibold : .regular)
                if row.isOverBudget {
                    overBudgetTag
                }
            }
            .padding(.leading, Spacing.l + CGFloat(row.depth) * Spacing.l)
            Spacer()
            Text(session.formatted(row.budgeted))
                .font(.saldimaAmount)
                .foregroundStyle(.secondary)
                .frame(minWidth: 64, alignment: .trailing)
            Text(session.formatted(row.actual))
                .font(.saldimaAmount)
                .frame(minWidth: 64, alignment: .trailing)
            Text(session.formatted(row.difference))
                .font(.saldimaAmount)
                .foregroundStyle(row.difference.num < 0 ? .red : .primary)
                .frame(minWidth: 64, alignment: .trailing)
        }
    }

    private var overBudgetTag: some View {
        HStack(spacing: 2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            Text("Over")
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.red)
    }

    // MARK: - Charts (Phase 3 of the redesign: additive, alongside every text statement above)

    /// Expense-by-category: one bar per top-level Expense category, sorted
    /// largest first, with a 9th-and-beyond category folded into "Other"
    /// rather than a generated hue (`ReportCharts.expenseByCategory`).
    /// Horizontal bars so every category name reads at phone width without
    /// rotated axis labels.
    @ViewBuilder
    private var expenseByCategoryChart: some View {
        let shares = expenseCategoryShares
        if shares.isEmpty {
            ContentUnavailableView(
                "No expenses in this period",
                systemImage: "chart.bar",
                description: Text("There is no expense activity to chart for the selected range.")
            )
        } else {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Expenses by category")
                    .font(.saldimaTitle)
                Text(periodCoveringLine)
                    .font(.saldimaCaption)
                    .foregroundStyle(.secondary)
                Chart(Array(shares.enumerated()), id: \.element.id) { index, share in
                    BarMark(
                        x: .value("Amount", share.amount.doubleValue),
                        y: .value("Category", share.name)
                    )
                    .foregroundStyle(share.name == "Other" ? ChartPalette.other : ChartPalette.categorical[index % ChartPalette.categorical.count])
                    .cornerRadius(4)
                    .annotation(position: .trailing) {
                        Text(session.formatted(share.amount))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: CGFloat(shares.count) * 32 + 20)
                .accessibilityLabel("Expenses by category, largest first")
            }
        }
    }

    /// Budget vs. actual: a grouped bar per top-level Expense category for
    /// the current period, colorblind-safe via a legend plus the
    /// "Over"/icon text tag on each affected statement line above --
    /// never color alone.
    @ViewBuilder
    private var budgetVsActualChart: some View {
        let rows = budgetPeriodRows.filter { $0.depth == 0 && $0.accountType == "EXPENSE" }
        if rows.isEmpty {
            ContentUnavailableView(
                "No budgeted expenses",
                systemImage: "chart.bar",
                description: Text("Budget some expense categories to see a budget-vs-actual chart.")
            )
        } else {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Budget vs. actual")
                    .font(.saldimaTitle)
                Chart(rows) { row in
                    BarMark(
                        x: .value("Category", row.name),
                        y: .value("Amount", row.budgeted.doubleValue),
                        width: .ratio(0.38)
                    )
                    .position(by: .value("Series", "Budgeted"))
                    .foregroundStyle(by: .value("Series", "Budgeted"))
                    .cornerRadius(4)
                    BarMark(
                        x: .value("Category", row.name),
                        y: .value("Amount", row.actual.doubleValue),
                        width: .ratio(0.38)
                    )
                    .position(by: .value("Series", "Actual"))
                    .foregroundStyle(by: .value("Series", "Actual"))
                    .cornerRadius(4)
                }
                .chartForegroundStyleScale(["Budgeted": ChartPalette.budgeted, "Actual": ChartPalette.actual])
                .chartLegend(position: .top, alignment: .leading)
                .frame(height: CGFloat(rows.count) * 56 + 40)
                .accessibilityLabel("Budgeted versus actual spending by category, for the current period")
                if rows.contains(where: \.isOverBudget) {
                    Text("Categories shown with \u{26A0}\u{FE0F} Over are over budget.")
                        .font(.saldimaCaption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var expenseCategoryShares: [ExpenseCategoryShare] {
        let lines = (try? StatementTree.lines(topLevel(types: ["EXPENSE"]), balances: periodBalances, negate: false)) ?? []
        let topLevelLines = lines.filter { $0.depth == 0 }
        return ReportCharts.expenseByCategory(topLevelLines: topLevelLines, maxCategories: 8)
    }

    // MARK: - Budget report data

    private var currentBudget: Budget? {
        session.budgets.sorted { $0.name < $1.name }.first
    }

    private var currentBudgetName: String { currentBudget?.name ?? "" }

    private var currentPeriodIndex: Int? {
        guard let budgetGrid else { return nil }
        return BudgetPeriodReport.currentPeriodIndex(periods: budgetGrid.periods, asOf: Self.isoDay(Date()))
    }

    private var budgetPeriodRows: [BudgetPeriodRow] {
        guard let budgetGrid, let periodIndex = currentPeriodIndex else { return [] }
        var budgeted: [Guid: Money] = [:]
        var actual: [Guid: Money] = [:]
        for row in budgetGrid.rows {
            if let amount = row.budgetedAmount(periodIndex: periodIndex) {
                budgeted[row.accountGuid] = amount
            }
            actual[row.accountGuid] = row.actualAmount(periodIndex: periodIndex)
        }
        let roots = topLevel(types: ["INCOME", "EXPENSE"])
        return (try? BudgetPeriodReport.rows(accounts: roots, budgeted: budgeted, actual: actual)) ?? []
    }

    private func loadBudgetGridIfNeeded() async {
        guard kind == .budgetReport, let budget = currentBudget else { return }
        budgetGrid = await session.budgetGrid(for: budget)
    }

    // MARK: - Shared helpers

    private var periodLine: String {
        let range = periodRange
        switch (range.from, range.to) {
        case (nil, nil):
            return "All time"
        case (let from?, let to?):
            return "For the period \(from) to \(to)"
        case (let from?, nil):
            return "Since \(from)"
        case (nil, let to?):
            return "Through \(to)"
        }
    }

    private var periodCoveringLine: String {
        let range = periodRange
        guard let from = range.from, let to = range.to else { return periodLine }
        return StatementTree.periodCoveringLine(from: from, to: to)
    }

    private func cashTotal(in balances: [Guid: Money], accounts: Set<Guid>) -> Money {
        accounts.reduce(Money.zero) { sum, guid in
            guard let balance = balances[guid] else { return sum }
            return (try? Money.add(sum, balance)) ?? sum
        }
    }

    private var flat: [Account] {
        func walk(_ nodes: [Account]) -> [Account] {
            nodes.flatMap { [$0] + walk($0.children) }
        }
        return walk(session.accounts)
    }

    private static func isoDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// One calendar day before an ISO day string -- used for "cash at the
    /// start of the period" (the balance up to, but not including, `from`).
    private static func dayBefore(_ isoDay: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: isoDay),
              let previous = Calendar(identifier: .gregorian).date(byAdding: .day, value: -1, to: date)
        else {
            return isoDay
        }
        return Self.isoDay(previous)
    }

    /// Balances from every split whose transaction date falls within
    /// `from...to` (either bound omitted means unbounded on that side).
    private func balances(from: String? = nil, to: String? = nil) -> [Guid: Money] {
        var totals: [Guid: Money] = [:]
        for transaction in session.transactions {
            let day = String(transaction.date.prefix(10))
            if let from, day < from { continue }
            if let to, day > to { continue }
            for split in transaction.splits {
                let running = totals[split.accountGuid] ?? .zero
                totals[split.accountGuid] = (try? Money.add(running, split.value)) ?? running
            }
        }
        return totals
    }

    private var asOfBalances: [Guid: Money] {
        balances(to: Self.isoDay(asOf))
    }

    /// `nil` for `.allTime` and `.custom` means "unbounded" on that side,
    /// the same convention `balances(from:to:)` uses.
    private var periodRange: (from: String?, to: String?) {
        let calendar = Calendar(identifier: .gregorian)
        switch preset {
        case .allTime:
            return (nil, nil)
        case .custom:
            return (Self.isoDay(customFrom), Self.isoDay(customTo))
        case .thisMonth:
            guard let interval = calendar.dateInterval(of: .month, for: Date()) else { return (nil, nil) }
            return (Self.isoDay(interval.start), Self.isoDay(interval.end.addingTimeInterval(-1)))
        case .thisQuarter:
            let today = Date()
            let month = calendar.component(.month, from: today)
            let quarterStartMonth = ((month - 1) / 3) * 3 + 1
            var components = calendar.dateComponents([.year], from: today)
            components.month = quarterStartMonth
            components.day = 1
            guard let start = calendar.date(from: components),
                  let end = calendar.date(byAdding: DateComponents(month: 3, day: -1), to: start)
            else {
                return (nil, nil)
            }
            return (Self.isoDay(start), Self.isoDay(end))
        case .thisYear:
            guard let interval = calendar.dateInterval(of: .year, for: Date()) else { return (nil, nil) }
            return (Self.isoDay(interval.start), Self.isoDay(interval.end.addingTimeInterval(-1)))
        }
    }

    private var periodBalances: [Guid: Money] {
        let range = periodRange
        return balances(from: range.from, to: range.to)
    }

    private var rows: [Row] {
        flat.compactMap { account in
            guard let balance = asOfBalances[account.guid], balance != .zero else { return nil }
            return Row(name: account.name, value: balance, type: account.accountType)
        }
    }

    private struct Totals {
        var debits = Money.zero
        var credits = Money.zero
        var assets = Money.zero
        var liabilities = Money.zero
        var equity = Money.zero
        var revenue = Money.zero
        var expenses = Money.zero
        var retained = Money.zero
        var profit = Money.zero
    }

    private func totals(from balances: [Guid: Money]) -> Totals {
        var result = Totals()
        for account in flat {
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
        result.retained = (try? Money.add(result.revenue, result.expenses).negated()) ?? .zero
        result.profit = result.retained
        return result
    }

    private var asOfTotals: Totals { totals(from: asOfBalances) }
    private var periodTotals: Totals { totals(from: periodBalances) }
}

#Preview {
    ReportsView(session: BookSession())
}
