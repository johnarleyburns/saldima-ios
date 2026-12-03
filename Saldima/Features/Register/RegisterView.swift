// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

/// Desktop GnuCash's real per-account ledger: Date, Num, Description (with
/// the Transfer account shown beneath it, GnuCash's Double Line
/// convention), R (reconcile status), Deposit, Withdrawal, Balance --
/// never a single generic signed-amount column. All three real register
/// styles work (`RegisterStyle`, `Saldima/../SaldimaCore/RegisterPresentation.swift`
/// carries the actual rendering rules, tested there). The floating
/// Present/Cleared/Reconciled/Projected-Minimum summary dock is real
/// Liquid Glass (`SaldimaGlassDock`); the ledger itself stays plain
/// content, per WWDC25's "keep dense tableview content in the content
/// layer" guidance.
///
/// GnuCash's "Num" column (a check/reference number, `trn:num` in the XML
/// schema) is rendered but always blank: this app's `StoredTransaction`
/// has no `num` field yet, so there is nothing to show. Adding real
/// persistence for it (XML read/write, `BookStore.post`, an entry field)
/// is a cross-cutting core-model change outside a Register/Reconcile
/// visual redesign's scope -- flagged rather than guessed at.
struct RegisterView: View {
    let session: BookSession
    let account: Account

    @State private var style: RegisterStyle = .basicLedger
    @State private var cursorGuid: Guid?
    @State private var composing = false
    @State private var reconciling = false
    @State private var voidingTransaction: StoredTransaction?
    @State private var searchText = ""

    private enum Column {
        static let date: CGFloat = 54
        static let num: CGFloat = 36
        static let flag: CGFloat = 28
        static let amount: CGFloat = 78
    }

    private var accountNames: [Guid: String] {
        Dictionary(uniqueKeysWithValues: session.accountOptions().map { ($0.guid, $0.name) })
    }

    private var rows: [RegisterRow] {
        (try? registerRows(transactions: session.transactions, accountGuid: account.guid)) ?? []
    }

    private var filteredRows: [RegisterRow] {
        guard !searchText.isEmpty else { return rows }
        let names = accountNames
        return rows.filter { matchesJournalSearch($0.transaction, query: searchText, accountNames: names) }
    }

    private var summary: RegisterSummary {
        (try? registerSummary(transactions: session.transactions, accountGuid: account.guid, asOf: Self.isoDate(Date())))
            ?? RegisterSummary(present: .zero, cleared: .zero, reconciled: .zero, projectedMinimum: .zero)
    }

    // No `NavigationStack` here: this view is pushed as a `NavigationLink`
    // destination from `AccountsView`'s own stack (its leaf-row tap, the
    // mockup-fidelity audit's own fix) as well as presented as a sheet's
    // root content (`RegisterAccountPickerView`, `AccountsView`'s debug
    // screenshot branch) -- those two sheet call sites each wrap this in
    // their own `NavigationStack`. Self-wrapping unconditionally would
    // nest a second `NavigationStack` inside the first when pushed, a
    // discouraged SwiftUI pattern -- fixed here (#113), kept since it's
    // good practice regardless of the header bug below, which turned out
    // to have a different, unrelated real cause.
    var body: some View {
        Group {
            if rows.isEmpty {
                ContentUnavailableView {
                    Label("No transactions", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("Post a journal entry to start this account's register.")
                } actions: {
                    Button("New transaction") { composing = true }
                        .buttonStyle(.glassProminent)
                }
            } else if filteredRows.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                VStack(spacing: 0) {
                    Picker("Register style", selection: $style) {
                        ForEach(RegisterStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, Spacing.m)
                    .padding(.top, Spacing.s)
                    .padding(.bottom, Spacing.xs)
                    .accessibilityIdentifier("register.style")

                    ScrollView {
                        // `headerRow` used to be this stack's pinned
                        // `Section` header (`pinnedViews: [.sectionHeaders]`)
                        // so it would stick to the top while scrolling.
                        // That's the real root cause of the half-screen
                        // blank-space bug a physical device reproduced via
                        // the real tap-account-row push navigation (#110)
                        // but a sheet-presented `RegisterView` and a static
                        // debug-launch screenshot never did: a *pinned*
                        // section header is measured and positioned by a
                        // separate overlay pass tied to the scroll
                        // viewport's own geometry, and that pass can run
                        // against a transient, not-yet-settled width while
                        // a `NavigationLink` push is still animating in
                        // (the view slides in from off-screen) -- a sheet
                        // never does that partial-width slide, so the bug
                        // never showed up there. `#112`'s `.fixedSize` on
                        // `headerRow` forced its *height* back to ideal,
                        // but ideal-at-a-given-width is still exactly the
                        // kind of query that transient pinning pass could
                        // feed a bad width into, which is consistent with
                        // that fix alone not holding up on a real push.
                        // `#115` removed the pinning itself (this used to
                        // be a pinned `LazyVStack` `Section` header).
                        //
                        // What `#115` kept -- and this fix removes -- is
                        // `LazyVStack` itself. A real device screenshot
                        // (2026-12-03) still showed a large blank band
                        // directly below the header, after #115 shipped:
                        // `LazyVStack` lazily measures/positions off-screen
                        // children using estimated geometry that can go
                        // stale across an environment change (a Dynamic
                        // Type change in particular -- exactly what this
                        // screenshot's wrapped header/amount text shows was
                        // in play), leaving a blank gap sized for the old
                        // geometry until something forces a re-layout.
                        // `RegisterView` is the only screen in this app
                        // that ever used `LazyVStack` for its own rows at
                        // all; `AccountsView` uses a real `List` and
                        // `BudgetsView.BudgetPeriodView` uses a plain,
                        // ordinary (non-lazy) `VStack` inside its
                        // `ScrollView`, and neither has ever reported this
                        // class of bug. A register is bounded (one
                        // account's transaction history, not an endless
                        // feed), so matching that proven pattern -- a plain
                        // `VStack`, laid out eagerly like every other
                        // screen in this app -- costs negligible
                        // performance and removes the one layout mechanism
                        // unique to this screen that could still produce a
                        // stale-geometry gap.
                        VStack(spacing: 0) {
                            headerRow
                            ForEach(filteredRows) { row in
                                ledgerRow(row)
                            }
                            blankRow
                        }
                        // The register's six fixed-width columns (`Column`,
                        // below) need to stay legibly compact rather than
                        // wrap as the OS text-size setting grows -- see
                        // `DesignTokens.RegisterTable`'s doc comment for the
                        // real-device bug this fixes. Scoped to just this
                        // table (not the whole screen) so the nav bar,
                        // search field and style picker keep scaling
                        // normally.
                        .dynamicTypeSize(...RegisterTableScale.maximum)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !rows.isEmpty {
                summaryDock
            }
        }
        .navigationTitle(account.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Description, memo or account")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    composing = true
                } label: {
                    Label("New transaction", systemImage: "plus")
                }
                .accessibilityIdentifier("register.add")
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    reconciling = true
                } label: {
                    Label("Reconcile", systemImage: "checkmark.circle")
                }
                .accessibilityIdentifier("register.reconcile")
            }
        }
        .sheet(isPresented: $composing) {
            NewTransactionSheet(session: session, account: account)
        }
        .sheet(isPresented: $reconciling) {
            // `ReconcileView` is now a pure content view with no
            // `NavigationStack`/dismiss of its own (the top-level
            // Reconcile tab owns both) -- this call site still presents
            // it as a one-off sheet for "jump straight into reconciling
            // this account from its register," so it supplies its own
            // `NavigationStack` here. Its breadcrumb account-switcher
            // isn't meaningful in this fixed-account shortcut (there's no
            // tab-level selection to hand off to), so tapping it just
            // closes this sheet back to the register.
            NavigationStack {
                ReconcileView(session: session, account: account, onChangeAccount: { reconciling = false })
            }
        }
        .sheet(item: $voidingTransaction) { transaction in
            VoidTransactionSheet(transactionDescription: transaction.description) { reason in
                Task { await session.voidTransaction(transaction.guid, reason: reason) }
            }
        }
    }

    // MARK: Ledger rows

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Text("Date").frame(width: Column.date, alignment: .leading)
            Text("Num").frame(width: Column.num, alignment: .leading)
            Text("Description").frame(maxWidth: .infinity, alignment: .leading)
            Text("R").frame(width: Column.flag, alignment: .center)
            Text(style == .transactionJournal ? "Tot Deposit" : "Deposit")
                .frame(width: Column.amount, alignment: .trailing)
            Text(style == .transactionJournal ? "Tot Withdrawal" : "Withdrawal")
                .frame(width: Column.amount, alignment: .trailing)
            Text("Balance").frame(width: Column.amount, alignment: .trailing)
        }
        .font(.saldimaCaption.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(RegisterTableScale.minimumScaleFactor)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    @ViewBuilder
    private func ledgerRow(_ row: RegisterRow) -> some View {
        VStack(spacing: 0) {
            mainRow(row)
            Divider()
            if registerShouldShowSplitDetail(style: style, transactionGuid: row.transactionGuid, cursorGuid: cursorGuid) {
                ForEach(registerSplitDetailRows(transaction: row.transaction, accountGuid: account.guid)) { split in
                    detailRow(split)
                    Divider()
                }
            }
        }
    }

    private func mainRow(_ row: RegisterRow) -> some View {
        let isCursor = style == .autoSplit && cursorGuid == row.transactionGuid
        let transferLine = registerTransferLine(transaction: row.transaction, accountGuid: account.guid, accountNames: accountNames)
        return HStack(alignment: .top, spacing: Spacing.xs) {
            Text(Self.shortDate(row.date))
                .font(.saldimaCaption)
                .frame(width: Column.date, alignment: .leading)
            Text(row.num)
                .font(.saldimaCaption)
                .foregroundStyle(.secondary)
                .frame(width: Column.num, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(row.description)
                        .font(.saldimaBody)
                        .lineLimit(1)
                    if row.voided {
                        Text("VOID")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.red.opacity(0.15), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
                if style != .transactionJournal {
                    Group {
                        if transferLine == splitTransactionPlaceholder {
                            Text(transferLine).italic()
                        } else {
                            Text(transferLine)
                        }
                    }
                    .font(.saldimaCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            reconcileFlag(row)
                .frame(width: Column.flag, alignment: .center)
            Text(row.value.num > 0 ? session.formatted(row.value) : "")
                .font(.saldimaAmount)
                .frame(width: Column.amount, alignment: .trailing)
            Text(row.value.num < 0 ? session.formatted(row.value.negated()) : "")
                .font(.saldimaAmount)
                .frame(width: Column.amount, alignment: .trailing)
            Text(session.formatted(row.runningBalance))
                .font(.saldimaAmount.weight(.semibold))
                .foregroundStyle(row.runningBalance.num < 0 ? .red : .primary)
                .frame(width: Column.amount, alignment: .trailing)
        }
        // Belt-and-suspenders alongside the `.dynamicTypeSize` clamp on
        // the whole table (see `DesignTokens.RegisterTable`'s doc
        // comment): a real device's font metrics for `Column.amount`'s
        // fixed width can still be tighter than the simulator's, so these
        // cells shrink toward `RegisterTableScale.minimumScaleFactor`
        // rather than wrap onto a second line -- exactly what the real
        // device screenshot showed every Balance-column amount doing.
        .lineLimit(1)
        .minimumScaleFactor(RegisterTableScale.minimumScaleFactor)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(isCursor ? Color.yellow.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            guard style == .autoSplit else { return }
            cursorGuid = (cursorGuid == row.transactionGuid) ? nil : row.transactionGuid
        }
        .contextMenu {
            if row.voided {
                Button("Unvoid") {
                    Task { await session.unvoidTransaction(row.transactionGuid) }
                }
            } else {
                Button("Void", role: .destructive) {
                    voidingTransaction = row.transaction
                }
            }
        }
    }

    private func detailRow(_ split: StoredSplit) -> some View {
        HStack(alignment: .top, spacing: Spacing.xs) {
            Color.clear.frame(width: Column.date + Column.num + Spacing.xs)
            VStack(alignment: .leading, spacing: 1) {
                Text(accountNames[split.accountGuid] ?? "Account")
                    .font(.saldimaCaption)
                if !split.memo.isEmpty {
                    Text(split.memo)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: Column.flag)
            Text(split.value.num > 0 ? session.formatted(split.value) : "")
                .font(.saldimaCaption)
                .frame(width: Column.amount, alignment: .trailing)
            Text(split.value.num < 0 ? session.formatted(split.value.negated()) : "")
                .font(.saldimaCaption)
                .frame(width: Column.amount, alignment: .trailing)
            Color.clear.frame(width: Column.amount)
        }
        .lineLimit(1)
        .minimumScaleFactor(RegisterTableScale.minimumScaleFactor)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 3)
        .background(Color(uiColor: .tertiarySystemBackground))
    }

    /// GnuCash's always-present blank entry row at the bottom of the
    /// ledger: tapping it (same as the toolbar "+") opens the entry sheet.
    private var blankRow: some View {
        Button {
            composing = true
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(Self.shortDate(Self.isoDate(Date())))
                    .font(.saldimaCaption)
                    .foregroundStyle(.secondary)
                    .frame(width: Column.date, alignment: .leading)
                Color.clear.frame(width: Column.num)
                Text("New transaction")
                    .font(.saldimaBody.italic())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: Column.flag)
                Color.clear.frame(width: Column.amount)
                Color.clear.frame(width: Column.amount)
                Color.clear.frame(width: Column.amount)
            }
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("register.blankRow")
    }

    /// Tapping cycles n &harr; c; only the Reconcile flow itself ever sets
    /// y (and "v", voided, never changes here either).
    private func reconcileFlag(_ row: RegisterRow) -> some View {
        let state = row.reconcileState
        let isLocked = state == "y" || state == "v"
        return Button {
            guard let splitGuid = row.splitGuid, !isLocked else { return }
            let next = state == "n" ? "c" : "n"
            Task {
                await session.setSplitReconcileState(
                    transactionGuid: row.transactionGuid, splitGuid: splitGuid, state: next, reconcileDate: nil
                )
            }
        } label: {
            Text(state.isEmpty ? "n" : state)
                .font(.caption2.bold())
                .frame(width: 22, height: 20)
                .background(reconcileFlagBackground(state), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .foregroundStyle(reconcileFlagForeground(state))
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
        .accessibilityLabel("Reconcile status \(state)")
    }

    private func reconcileFlagBackground(_ state: String) -> Color {
        switch state {
        case "y": .accentColor
        case "c": Color.accentColor.opacity(0.15)
        default: .clear
        }
    }

    private func reconcileFlagForeground(_ state: String) -> Color {
        state == "y" ? .white : (state == "c" ? .accentColor : .secondary)
    }

    // MARK: Summary dock

    private var summaryDock: some View {
        SaldimaGlassDock {
            HStack(spacing: Spacing.m) {
                summaryFigure("Present", summary.present)
                summaryFigure("Cleared", summary.cleared)
                summaryFigure("Reconciled", summary.reconciled)
                summaryFigure("Proj. Min.", summary.projectedMinimum)
            }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
    }

    private func summaryFigure(_ title: String, _ value: Money) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.saldimaCaption)
                .foregroundStyle(.secondary)
            Text(session.formatted(value))
                .font(.saldimaAmount.weight(.semibold))
                .foregroundStyle(value.num < 0 ? .red : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Dates

    private static func isoDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func shortDate(_ iso: String) -> String {
        guard iso.count >= 10 else { return iso }
        let month = iso[iso.index(iso.startIndex, offsetBy: 5)...].prefix(2)
        let day = iso[iso.index(iso.startIndex, offsetBy: 8)...].prefix(2)
        return "\(month)/\(day)"
    }
}

/// Replaces the old fixed-row-count split editor (`splitRowCount = 6`,
/// always rendered) with a dynamic add-row/remove-row flow -- starting at
/// exactly the two splits a simple transaction needs, "+ Add split" to
/// grow, swipe-to-remove to shrink (never below two) -- backed by
/// `SplitRowsEditor`/`validatedSplits`, tested in `SplitRowsEditorTests`.
/// Opened from a specific account's register, that account pre-fills the
/// first split row as a convenience; opened generically it starts blank.
private struct NewTransactionSheet: View {
    let session: BookSession
    /// Mints this sheet's own ephemeral split-row identities (never
    /// written to the book -- see `SplitRowsEditor`'s own doc comment).
    /// A plain `SystemIDGenerator()` is fine here the same way
    /// `BookSession`'s own default argument is: each id only needs to be
    /// unique within this one sheet's lifetime.
    private let ids: any IDGenerator = SystemIDGenerator()

    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var description = ""
    @State private var editor: SplitRowsEditor
    @State private var localError: String?

    init(session: BookSession, account: Account? = nil) {
        self.session = session
        var initial = SplitRowsEditor(ids: ids)
        if let account {
            initial.rows[0].account = account.guid
        }
        _editor = State(initialValue: initial)
    }

    private var options: [(guid: Guid, name: String, depth: Int)] {
        session.accountOptions()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    TextField("Description", text: $description)
                        .accessibilityIdentifier("transaction.description")
                }
                Section {
                    Text("Each split takes a signed amount; the splits used must sum to zero.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ForEach($editor.rows) { $row in
                        VStack(alignment: .leading, spacing: 4) {
                            Picker("Account", selection: $row.account) {
                                Text("Choose").tag(Guid?.none)
                                ForEach(options, id: \.guid) { option in
                                    Text(option.name).tag(Guid?.some(option.guid))
                                }
                            }
                            TextField("Amount", text: $row.amountText)
                                .keyboardType(.decimalPad)
                        }
                        .accessibilityIdentifier("transaction.split.\(row.id)")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if editor.rows.count > SplitRowsEditor.minimumRows {
                                Button(role: .destructive) {
                                    editor.removeRow(id: row.id)
                                } label: {
                                    Label("Remove", systemImage: "minus.circle")
                                }
                            }
                        }
                    }
                    Button {
                        editor.addRow(ids: ids)
                    } label: {
                        Label("Add split", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("transaction.addSplit")
                }
                if let localError {
                    Text(localError).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("New transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") { post() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
    }

    private func post() {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            localError = "Enter a description."
            return
        }
        let splits: [(account: Guid, amount: Money)]
        do {
            splits = try validatedSplits(rows: editor.rows, fraction: session.fraction)
        } catch SplitRowsValidationError.tooFewSplits {
            localError = "Use at least two splits."
            return
        } catch {
            localError = "Fill in every split used: an account and a non-zero amount."
            return
        }
        Task {
            if await session.post(date: date, description: trimmed, splits: splits) {
                dismiss()
            } else {
                localError = session.lastError
            }
        }
    }
}

/// Replaces the old "Void transaction" `alert` with a `TextField` inside
/// it -- a real multi-field workflow (a required reason) crammed into a
/// control meant for a single yes/no confirmation -- with a proper small
/// sheet.
private struct VoidTransactionSheet: View {
    let transactionDescription: String
    let onVoid: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Transaction", value: transactionDescription)
                    TextField("Reason", text: $reason)
                        .accessibilityIdentifier("register.void.reason")
                } footer: {
                    Text("The transaction stays in the register for audit, but no longer affects any balance.")
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("Void transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Void", role: .destructive) {
                        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else {
                            error = "Enter a reason to void this transaction."
                            return
                        }
                        onVoid(trimmed)
                        dismiss()
                    }
                    .accessibilityIdentifier("register.void.confirm")
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        RegisterView(
            session: BookSession(),
            account: Account(
                guid: Guid(String(repeating: "1", count: 32))!,
                name: "Checking Account",
                accountType: "BANK",
                parentGuid: nil,
                hidden: false,
                placeholder: false
            )
        )
    }
}
