// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

private func isoDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

/// Desktop GnuCash's "Budgets" (Actions -> Budget): list, create, edit and
/// delete budgets, and a grid screen (accounts down, periods across) for
/// entering budgeted amounts with a live "actual" readout -- mirrors the
/// web engine's locked design (`johnarleyburns/saldima#102`). The
/// recurrence is immutable once created, the same convention scheduled
/// transactions use: change it by deleting and recreating the budget.
struct BudgetsView: View {
    let session: BookSession
    @State private var composing = false
    @State private var editing: Budget?

    var body: some View {
        #if DEBUG
        // mockup-fidelity-audit.yml's debug launch-argument navigation
        // (AccountsView.runDebugScreenshotSetupIfNeeded) seeds a real
        // budget before presenting this sheet, specifically so the
        // capture lands on the real per-period report -- the same
        // screen a person reaches by tapping into a budget -- rather
        // than only this list.
        if DebugScreenshotTarget.parse(ProcessInfo.processInfo.arguments) == .budgets,
            let firstBudget = session.budgets.sorted(by: { $0.name < $1.name }).first
        {
            NavigationStack {
                BudgetPeriodView(session: session, budget: firstBudget)
            }
        } else {
            normalBody
        }
        #else
        normalBody
        #endif
    }

    private var normalBody: some View {
        NavigationStack {
            Group {
                if session.budgets.isEmpty {
                    ContentUnavailableView {
                        Label("No budgets", systemImage: "tablecells")
                    } description: {
                        Text("Create a budget to track planned amounts against actual spending, by account and period.")
                    } actions: {
                        Button("New budget") { composing = true }
                            .buttonStyle(.glassProminent)
                            .disabled(!session.isOpen)
                    }
                } else {
                    List {
                        ForEach(session.budgets.sorted { $0.name < $1.name }) { budget in
                            NavigationLink {
                                BudgetPeriodView(session: session, budget: budget)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(budget.name)
                                        .font(.headline)
                                    Text(summary(budget))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) {
                                    Task { await session.delete(budget) }
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button("Edit") { editing = budget }
                                    .tint(.blue)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Budgets")
            .toolbar {
                if session.isOpen {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            composing = true
                        } label: {
                            Label("New budget", systemImage: "plus")
                        }
                        .accessibilityIdentifier("budgets.add")
                    }
                }
            }
            .sheet(isPresented: $composing) {
                NewBudgetSheet(session: session)
            }
            .sheet(item: $editing) { budget in
                EditBudgetSheet(session: session, budget: budget)
            }
        }
    }

    private func summary(_ budget: Budget) -> String {
        let recurrence = budget.recurrence
        let noun = recurrence.periodType.displayNoun
        let cadence = recurrence.multiplier > 1 ? "Every \(recurrence.multiplier) \(noun)s" : "Every \(noun)"
        let periods = budget.periodCount == 1 ? "1 period" : "\(budget.periodCount) periods"
        return "\(cadence) \u{00b7} \(periods), starting \(recurrence.start)"
    }
}

private struct NewBudgetSheet: View {
    let session: BookSession

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var start = Date()
    @State private var periodType = PeriodType.month
    @State private var multiplier = 1
    @State private var weekendAdjust = WeekendAdjust.none
    @State private var periodCount = 12
    @State private var localError: String?

    /// Desktop GnuCash's own budget editor only offers repeating period
    /// types -- "once" would make every period after the first undefined.
    private var periodTypes: [PeriodType] { PeriodType.allCases.filter { $0 != .once } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("budgets.name")
                    TextField("Description (optional)", text: $description)
                    DatePicker("First period starts", selection: $start, displayedComponents: .date)
                }

                Section("Recurrence") {
                    Picker("Each period is", selection: $periodType) {
                        ForEach(periodTypes, id: \.self) { period in
                            Text(period.displayNoun.capitalized).tag(period)
                        }
                    }
                    Stepper(
                        "Every \(multiplier) \(periodType.displayNoun)\(multiplier > 1 ? "s" : "")",
                        value: $multiplier, in: 1...30
                    )
                    Picker("If a period boundary falls on a weekend", selection: $weekendAdjust) {
                        ForEach(WeekendAdjust.allCases, id: \.self) { adjust in
                            Text(adjust.displayName).tag(adjust)
                        }
                    }
                }

                Section("Periods") {
                    Stepper("\(periodCount) period\(periodCount == 1 ? "" : "s")", value: $periodCount, in: 1...999)
                }

                if let localError {
                    Text(localError).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("New budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            localError = "Enter a name."
            return
        }
        let startText = isoDate(start)
        let draft = BudgetDraft(
            name: trimmed,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            periodCount: periodCount,
            recurrence: Recurrence(
                periodType: periodType,
                multiplier: multiplier,
                start: startText,
                weekendAdjust: weekendAdjust
            )
        )
        Task {
            if await session.saveBudget(draft) {
                dismiss()
            } else {
                localError = session.lastError
            }
        }
    }
}

/// Only name, description and periodCount are editable here -- the
/// recurrence is shown read-only; change it by deleting and recreating
/// the budget, matching the web engine's own `UpdateBudgetInput`.
private struct EditBudgetSheet: View {
    let session: BookSession
    let budget: Budget

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var description: String
    @State private var periodCount: Int
    @State private var localError: String?

    init(session: BookSession, budget: Budget) {
        self.session = session
        self.budget = budget
        _name = State(initialValue: budget.name)
        _description = State(initialValue: budget.description)
        _periodCount = State(initialValue: budget.periodCount)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Description (optional)", text: $description)
                }
                Section("Periods") {
                    Stepper("\(periodCount) period\(periodCount == 1 ? "" : "s")", value: $periodCount, in: 1...999)
                }
                Section("Recurrence") {
                    Text(recurrenceDescription)
                        .foregroundStyle(.secondary)
                    Text("To change the recurrence, delete this budget and create a new one.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let localError {
                    Text(localError).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("Edit budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
    }

    private var recurrenceDescription: String {
        let recurrence = budget.recurrence
        let noun = recurrence.periodType.displayNoun
        let cadence = recurrence.multiplier > 1 ? "Every \(recurrence.multiplier) \(noun)s" : "Every \(noun)"
        return "\(cadence), starting \(recurrence.start)"
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            localError = "Enter a name."
            return
        }
        let draft = BudgetEditDraft(
            name: trimmed,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            periodCount: periodCount
        )
        Task {
            if await session.updateBudget(budget.guid, with: draft) {
                dismiss()
            } else {
                localError = session.lastError
            }
        }
    }
}

/// The mockup's "one period at a time" drill-in, and now the default
/// view a budget opens to: Budgeted/Actual/Difference for a single
/// period, parent rows rolling up children, large touch targets, and an
/// explicit "Over budget" label+icon on an over-budget line (never color
/// alone). Replaces the old `BudgetGridView`'s fixed-width, every-
/// period-at-once `Grid` as the primary path -- that view's underlying
/// data/editing logic is unchanged and still reachable from here as a
/// secondary, "power user" view (the toolbar's "Full grid").
struct BudgetPeriodView: View {
    let session: BookSession
    let budget: Budget

    @State private var grid: BudgetGrid?
    @State private var periodIndex = 0
    @State private var showingFullGrid = false

    var body: some View {
        Group {
            if let grid {
                if grid.periods.isEmpty {
                    ContentUnavailableView("No periods", systemImage: "tablecells")
                } else {
                    content(grid: grid)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(budget.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Full grid") { showingFullGrid = true }
                    .accessibilityIdentifier("budgets.period.fullGrid")
            }
        }
        .sheet(isPresented: $showingFullGrid) {
            NavigationStack {
                BudgetGridView(session: session, budget: budget)
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func content(grid: BudgetGrid) -> some View {
        let rows = periodRows(grid: grid)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                periodNavigator(grid: grid)
                summaryCard(rows: rows)
                SaldimaCard(padding: 0) {
                    if rows.isEmpty {
                        ContentUnavailableView(
                            "No budgeted accounts",
                            systemImage: "tablecells",
                            description: Text("Nothing was budgeted and nothing posted in this period.")
                        )
                        .padding(Spacing.l)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(rows) { row in
                                periodRow(row)
                                if row.id != rows.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                }
            }
            .padding(Spacing.m)
        }
    }

    // MARK: Period navigator

    private func periodNavigator(grid: BudgetGrid) -> some View {
        HStack {
            Button {
                periodIndex = max(0, periodIndex - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous period")
            .disabled(periodIndex == 0)

            Spacer(minLength: Spacing.s)
            VStack(spacing: 2) {
                Text(Self.periodLabel(grid.periods[periodIndex].start))
                    .font(.saldimaTitle)
                Text("Period \(periodIndex + 1) of \(grid.periods.count)")
                    .font(.saldimaCaption)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            Spacer(minLength: Spacing.s)

            Button {
                periodIndex = min(grid.periods.count - 1, periodIndex + 1)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next period")
            .disabled(periodIndex == grid.periods.count - 1)
        }
        .buttonStyle(.bordered)
    }

    // MARK: Summary

    private func summaryCard(rows: [BudgetPeriodRow]) -> some View {
        let topLevelExpenses = rows.filter { $0.depth == 0 && $0.accountType == "EXPENSE" }
        let budgeted = topLevelExpenses.reduce(Money.zero) { (try? Money.add($0, $1.budgeted)) ?? $0 }
        let actual = topLevelExpenses.reduce(Money.zero) { (try? Money.add($0, $1.actual)) ?? $0 }
        let remaining = (try? Money.subtract(budgeted, actual)) ?? .zero
        let ratio = budgeted.doubleValue == 0 ? 0 : min(1, actual.doubleValue / budgeted.doubleValue)
        return SaldimaCard {
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack(spacing: Spacing.l) {
                    summaryFigure("Budgeted", session.formatted(budgeted))
                    summaryFigure("Actual", session.formatted(actual))
                    summaryFigure("Remaining", session.formatted(remaining), tint: remaining.num < 0 ? .red : .green)
                }
                ProgressView(value: ratio)
                    .tint(ratio >= 1 ? .red : .accentColor)
                    .accessibilityLabel("\(Int(ratio * 100)) percent of expense budget spent")
            }
        }
    }

    private func summaryFigure(_ title: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.saldimaCaption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.saldimaAmountLarge)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Rows

    private func periodRow(_ row: BudgetPeriodRow) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(row.name)
                    .font(row.isParent ? .saldimaTitle : .saldimaBody)
                if row.isOverBudget {
                    overBudgetTag
                }
                Spacer(minLength: Spacing.s)
            }
            // Budgeted/Actual/Difference stack on their own line at every
            // Dynamic Type size, rather than squeezing three fixed-width
            // trailing columns into one row -- the old `BudgetGridView`'s
            // 92pt-wide `TextField`s would clip at larger accessibility
            // text sizes; this flexible layout never does.
            HStack(spacing: Spacing.m) {
                figure("Budgeted", session.formatted(row.budgeted))
                figure("Actual", session.formatted(row.actual))
                figure("Diff.", session.formatted(row.difference), tint: row.difference.num < 0 ? .red : .secondary)
            }
        }
        .padding(.leading, Spacing.l + CGFloat(row.depth) * Spacing.l)
        .padding(.trailing, Spacing.l)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: 44, alignment: .leading)
    }

    private func figure(_ title: String, _ value: String, tint: Color = .secondary) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.saldimaAmount)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var overBudgetTag: some View {
        HStack(spacing: 2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            Text("Over budget")
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(.red)
    }

    // MARK: Data

    private func periodRows(grid: BudgetGrid) -> [BudgetPeriodRow] {
        var budgeted: [Guid: Money] = [:]
        var actual: [Guid: Money] = [:]
        for row in grid.rows {
            if let amount = row.budgetedAmount(periodIndex: periodIndex) {
                budgeted[row.accountGuid] = amount
            }
            actual[row.accountGuid] = row.actualAmount(periodIndex: periodIndex)
        }
        return (try? BudgetPeriodReport.rows(accounts: session.accounts, budgeted: budgeted, actual: actual)) ?? []
    }

    private func load() async {
        guard let loaded = await session.budgetGrid(for: budget) else { return }
        grid = loaded
        periodIndex = BudgetPeriodReport.currentPeriodIndex(periods: loaded.periods, asOf: isoDate(Date())) ?? 0
    }

    /// `yyyy-MM-dd` -> a locale-formatted day, e.g. "Nov 1, 2026" -- shown
    /// as the period's own start date rather than assuming every budget
    /// is monthly (a weekly or yearly budget's period doesn't have a
    /// single natural "month name").
    private static func periodLabel(_ isoDay: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: isoDay) else { return isoDay }
        let display = DateFormatter()
        display.dateStyle = .medium
        return display.string(from: date)
    }
}

/// Accounts x periods: enter a budgeted amount per account/period, see a
/// live computed "actual" alongside it, and save the whole grid in one
/// action -- matching the web engine's own `updateBudgetAmountsRoute`,
/// which the web PR explicitly chose over saving each cell separately.
/// Kept as a secondary "power user" view (reachable from
/// `BudgetPeriodView`'s toolbar) now that the per-period drill-in is the
/// default path; its own data/editing logic is unchanged.
struct BudgetGridView: View {
    let session: BookSession
    let budget: Budget

    @State private var grid: BudgetGrid?
    @State private var amounts: [Guid: [Int: String]] = [:]
    @State private var localError: String?
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let grid {
                if grid.rows.isEmpty {
                    ContentUnavailableView {
                        Label("No budgetable accounts yet", systemImage: "tablecells")
                    }
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                            GridRow {
                                Text("Account")
                                    .font(.caption.bold())
                                    .frame(width: 140, alignment: .leading)
                                ForEach(Array(grid.periods.enumerated()), id: \.offset) { _, period in
                                    Text(period.start)
                                        .font(.caption.bold())
                                        .frame(width: 92)
                                }
                            }
                            ForEach(grid.rows) { row in
                                GridRow {
                                    Text(row.accountName)
                                        .frame(width: 140, alignment: .leading)
                                    ForEach(row.budgeted.indices, id: \.self) { index in
                                        TextField("0.00", text: binding(accountGuid: row.accountGuid, periodIndex: index))
                                            .keyboardType(.decimalPad)
                                            .multilineTextAlignment(.trailing)
                                            .frame(width: 92)
                                            .accessibilityIdentifier("budgets.grid.\(row.accountGuid.rawValue).\(index)")
                                    }
                                }
                                GridRow {
                                    Text("actual")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    ForEach(row.actual.indices, id: \.self) { index in
                                        Text(session.formatted(row.actual[index]))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 92, alignment: .trailing)
                                    }
                                }
                            }
                        }
                        .padding()
                    }
                }
                if let localError {
                    Text(localError)
                        .foregroundStyle(.red)
                        .font(.footnote)
                        .padding(.horizontal)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(budget.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Save amounts") { save() }
                    .buttonStyle(.glassProminent)
                    .disabled(grid == nil || isSaving)
                    .accessibilityIdentifier("budgets.grid.save")
            }
        }
        .task { await load() }
    }

    private func binding(accountGuid: Guid, periodIndex: Int) -> Binding<String> {
        Binding(
            get: { amounts[accountGuid]?[periodIndex] ?? "" },
            set: { amounts[accountGuid, default: [:]][periodIndex] = $0 }
        )
    }

    private func load() async {
        guard let loaded = await session.budgetGrid(for: budget) else { return }
        var seeded: [Guid: [Int: String]] = [:]
        for row in loaded.rows {
            var periods: [Int: String] = [:]
            for (index, amount) in row.budgeted.enumerated() {
                if let amount { periods[index] = session.formatted(amount) }
            }
            seeded[row.accountGuid] = periods
        }
        grid = loaded
        amounts = seeded
    }

    private func save() {
        guard let grid else { return }
        var edits: [BookStore.BudgetAmountEdit] = []
        for row in grid.rows {
            for index in row.budgeted.indices {
                let text = (amounts[row.accountGuid]?[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    edits.append(BookStore.BudgetAmountEdit(accountGuid: row.accountGuid, periodIndex: index, amount: nil))
                    continue
                }
                guard let value = try? Money.parseHalfUp(text, fraction: session.fraction) else {
                    localError = "\"\(text)\" isn't a valid amount for \(row.accountName), period \(index)."
                    return
                }
                edits.append(BookStore.BudgetAmountEdit(accountGuid: row.accountGuid, periodIndex: index, amount: value))
            }
        }
        localError = nil
        isSaving = true
        Task {
            let success = await session.saveBudgetAmounts(budget.guid, edits: edits)
            isSaving = false
            if success {
                await load()
            } else {
                localError = session.lastError
            }
        }
    }
}

#Preview {
    BudgetsView(session: BookSession())
}
