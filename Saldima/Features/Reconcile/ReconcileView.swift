// SPDX-License-Identifier: AGPL-3.0-only
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

import SaldimaCore

/// Desktop GnuCash's real Reconcile window: two side-by-side panes titled
/// **Funds In** / **Funds Out** (GnuCash 5's own names, not "Deposits"/
/// "Withdrawals" -- that was an earlier, incorrect guess corrected during
/// mockup review), each a plain content-layer checklist with its own
/// running subtotal, a header of Statement Date/Starting Balance
/// (read-only, computed from already-reconciled splits)/Ending Balance/
/// "Include sub-accounts"/"Enter Interest Payment…", and a floating
/// Liquid Glass dock carrying the Reconciled Balance, the Difference
/// figure (must land on exactly 0.00 before "Finish" enables), and
/// "Postpone" alongside "Finish".
///
/// The actual arithmetic (Starting Balance, the Funds In/Out split, the
/// Difference/Finish-enablement rule) lives in
/// `SaldimaCore/ReconcileCalculations.swift`, tested there -- this view
/// only renders it.
///
/// A checked-off ("c"/cleared) split is persisted immediately on tap, not
/// only once "Finish" succeeds -- so an abandoned attempt leaves those
/// splits cleared indefinitely until "Reset" (the bulk undo for exactly
/// that stuck state) or "Finish" runs. "Postpone" does the same thing as
/// closing this screen: this app has no deferred/postponed *list* by
/// deliberate, repeated design decision elsewhere (Scheduled's "Skip",
/// `BookSession.deleteTransaction`'s own doc comment), but since checked
/// splits already persist immediately, "come back later" already works
/// today without one -- "Postpone" just surfaces that under GnuCash's own
/// familiar label, matching the mockup's dock layout, rather than adding
/// any new deferred-state machinery.
///
/// "View statement (PDF)…" switches this same screen into a combined
/// layout: the usual header/panes on top, the actual PDF (via PDFKit's
/// `PDFView`, wrapped as `PDFStatementPageView`) on the bottom. The PDF is
/// never saved or attached to the book -- a transient viewing aid for
/// this session only.
struct ReconcileView: View {
    let session: BookSession
    let account: Account
    /// Called when the breadcrumb line is tapped (issue 1): the tab-level
    /// container (`ReconcileTabView`) owns the actual account-picker
    /// sheet, since switching accounts never leaves the Reconcile tab.
    let onChangeAccount: () -> Void

    @State private var statementDate = Date()
    @State private var endingBalanceText = ""
    @State private var includeSubaccounts = false
    @State private var error: String?

    @State private var addingTransaction = false
    @State private var enteringInterest = false

    @State private var importingStatement = false
    @State private var confirmingReset = false

    @State private var showPdfPicker = false
    @State private var pdfDocument: PDFDocument?
    @State private var pdfError: String?

    /// "Select and delete…": distinct from "Reset" (which only ever
    /// clears this session's reconcile progress) -- this actually
    /// removes the underlying posted transactions, so it's gated by its
    /// own explicit confirmation.
    @State private var isSelectingToDelete = false
    @State private var selectedSplitsToDelete: Set<Guid> = []
    @State private var confirmingDelete = false
    @State private var deleteError: String?

    /// Issue 1's mockup-verified behavior for "Postpone": the approved
    /// mockup's own `#rec-postpone` handler never navigates anywhere (it
    /// can't -- it's already the top-level panel) and just confirms the
    /// in-progress checks are saved ("Postponed. Your checks are saved.").
    /// Checked ("c") splits already persist immediately on tap (this
    /// type's own doc comment), so there is nothing left for this button
    /// to actually do beyond that confirmation.
    @State private var showingPostponeConfirmation = false
    /// Set by `finish()` to the number of splits just marked "y", driving
    /// a confirmation alert -- replacing the old sheet-dismiss, which no
    /// longer makes sense once Reconcile is a top-level tab screen with
    /// nowhere to dismiss *to*.
    @State private var finishedSplitsCount: Int?

    private var accountGuids: Set<Guid> {
        reconcileAccountGuids(account, includeSubaccounts: includeSubaccounts)
    }

    private var startingBalance: Money {
        (try? reconcileStartingBalance(transactions: session.transactions, accountGuids: accountGuids)) ?? .zero
    }

    private var candidateRows: [ReconcileRow] {
        reconcileCandidateRows(
            transactions: session.transactions,
            accountGuids: accountGuids,
            statementDate: Self.isoDate(statementDate)
        )
    }

    private var panes: ReconcilePanes {
        reconcilePanes(candidateRows)
    }

    private var endingBalanceMoney: Money {
        let trimmed = endingBalanceText.trimmingCharacters(in: .whitespacesAndNewlines)
        return (try? Money.parse(trimmed.isEmpty ? "0" : trimmed, fraction: session.fraction)) ?? .zero
    }

    private var progress: ReconcileProgress {
        let checkedValues = candidateRows.filter(\.isPrechecked).map(\.value)
        return (try? reconcileProgress(startingBalance: startingBalance, checkedValues: checkedValues, endingBalance: endingBalanceMoney))
            ?? ReconcileProgress(reconciledBalance: startingBalance, difference: .zero)
    }

    var body: some View {
        Group {
            if let pdfDocument {
                combinedLayout(pdfDocument)
            } else {
                mainScrollContent
            }
        }
        .overlay(alignment: .bottom) {
            reconcileDock
        }
        .navigationTitle("Reconcile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isSelectingToDelete {
                    Button("Cancel") { cancelSelectingToDelete() }
                        .accessibilityIdentifier("reconcile.delete.cancel")
                }
            }
            ToolbarItemGroup(placement: .confirmationAction) {
                if isSelectingToDelete {
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Delete selected transactions")
                    .accessibilityIdentifier("reconcile.delete.confirm")
                    .disabled(selectedSplitsToDelete.isEmpty)
                } else if pdfDocument != nil {
                    Button("Done viewing statement") { self.pdfDocument = nil }
                        .accessibilityIdentifier("reconcile.donePdf")
                }
            }
            // Top-level tab chrome, same `.primaryAction` placement
            // `AccountsView`/`InvoicesView`/`ReceiptsView` each use for
            // their own top-level "+"-style menu -- replacing the old
            // `.confirmationAction` placement that made sense only while
            // this screen was a sheet with a facing "Close".
            ToolbarItem(placement: .primaryAction) {
                if !isSelectingToDelete && pdfDocument == nil {
                    Menu {
                        Button("Add transaction\u{2026}") { addingTransaction = true }
                            .accessibilityIdentifier("reconcile.addTransaction")
                        Button("Import statement\u{2026}") { importingStatement = true }
                            .accessibilityIdentifier("reconcile.importStatement")
                        Button("View statement (PDF)\u{2026}") { showPdfPicker = true }
                            .accessibilityIdentifier("reconcile.viewPdf")
                        Button("Select and delete\u{2026}") { startSelectingToDelete() }
                            .accessibilityIdentifier("reconcile.selectAndDelete")
                            .disabled(candidateRows.isEmpty)
                        Button("Reset", role: .destructive) { confirmingReset = true }
                            .accessibilityIdentifier("reconcile.reset")
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More options")
                    .accessibilityIdentifier("reconcile.more")
                }
            }
        }
        .sheet(isPresented: $importingStatement) {
            ImportStatementView(
                session: session,
                account: account,
                onStatementInfoExtracted: { extractedDate, extractedBalance in
                    if let extractedDate {
                        statementDate = extractedDate
                    }
                    if let extractedBalance {
                        endingBalanceText = extractedBalance
                    }
                }
            )
        }
        .sheet(isPresented: $addingTransaction) {
            ReconcileAddTransactionSheet(session: session, account: account)
        }
        .sheet(isPresented: $enteringInterest) {
            ReconcileAddTransactionSheet(session: session, account: account, isInterestPayment: true)
        }
        .fileImporter(
            isPresented: $showPdfPicker,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            handlePdfPicked(result)
        }
        .confirmationDialog(
            "Reset this reconcile?",
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) { resetReconcile() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Un-checks every transaction cleared in this session that hasn't been finished yet, and clears the statement date and ending balance fields. Already-reconciled transactions aren't affected."
            )
        }
        .confirmationDialog(
            "Delete \(selectedSplitsToDelete.count) transaction\(selectedSplitsToDelete.count == 1 ? "" : "s")?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleteSelectedTransactions() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This permanently removes the underlying posted transaction(s) -- unlike \u{201c}Reset,\u{201d} this cannot be undone."
            )
        }
        .alert(
            "Couldn't delete",
            isPresented: Binding(
                get: { deleteError != nil },
                set: { isPresented in if !isPresented { deleteError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
        .alert("Postponed", isPresented: $showingPostponeConfirmation) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your checks are saved.")
        }
        .alert(
            "Reconciled",
            isPresented: Binding(
                get: { finishedSplitsCount != nil },
                set: { isPresented in if !isPresented { finishedSplitsCount = nil } }
            )
        ) {
            Button("OK", role: .cancel) { finishedSplitsCount = nil }
        } message: {
            Text("\(finishedSplitsCount ?? 0) split\((finishedSplitsCount ?? 0) == 1 ? "" : "s") reconciled.")
        }
    }

    // MARK: Main layout

    private var mainScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                breadcrumbButton
                headerCard
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unreconciled")
                        .font(.saldimaCaption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Text("Cleared (c) items arrive pre-checked")
                        .font(.saldimaCaption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Spacing.m)

                if candidateRows.isEmpty {
                    Text("Nothing left to reconcile.")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Spacing.m)
                } else {
                    HStack(alignment: .top, spacing: Spacing.s) {
                        fundsPane(title: "Funds In", subtitle: AccountType.debitLabel(forRawValue: account.accountType) + "s", rows: panes.fundsIn)
                        fundsPane(title: "Funds Out", subtitle: AccountType.creditLabel(forRawValue: account.accountType) + "s", rows: panes.fundsOut)
                    }
                    .padding(.horizontal, Spacing.m)
                }

                if let error {
                    Text(error).foregroundStyle(.red).padding(.horizontal, Spacing.m)
                }
                if let pdfError {
                    Text(pdfError).foregroundStyle(.red).padding(.horizontal, Spacing.m)
                }
                // Clearance so the last row isn't hidden under the
                // floating dock.
                Color.clear.frame(height: 110)
            }
            .padding(.vertical, Spacing.m)
        }
    }

    /// The tappable account breadcrumb (issue 1): mirrors the approved
    /// mockup's own `.crumb` line (e.g. "Assets : Current Assets :
    /// **Checking Account**", `data-panel="reconcile"`) -- the only place
    /// in this app that renders this exact format, since no existing
    /// helper for it exists yet anywhere else (checked `RegisterView`
    /// first). Tapping it calls `onChangeAccount`, which
    /// `ReconcileTabView` wires up to its own account-picker sheet, so
    /// switching accounts never leaves this tab.
    private var breadcrumbButton: some View {
        Button(action: onChangeAccount) {
            HStack(spacing: Spacing.xs) {
                breadcrumbText
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.m)
        .accessibilityIdentifier("reconcile.changeAccount")
        .accessibilityLabel("Change account, currently \(account.name)")
    }

    // `some View`, not `Text` -- `.foregroundStyle` is a `View` modifier
    // (returns `some View`, not `Text`), so typing this as `Text` would
    // fight that; nothing downstream needs the narrower `Text` type.
    private var breadcrumbText: some View {
        let segments = accountBreadcrumbSegments(for: account.guid, in: session.accounts) ?? [account.name]
        let last = segments.last ?? account.name
        let ancestors = segments.dropLast()
        let prefix = ancestors.isEmpty ? "" : ancestors.map { "\($0) : " }.joined()
        // Each segment's font/weight is set *before* concatenation (not
        // on the combined result) so the bold on the last segment can't
        // be clobbered by a `.font()` applied afterward to the whole run.
        let prefixText = Text(prefix).font(.saldimaCaption)
        let lastText = Text(last).font(.saldimaCaption).fontWeight(.bold)
        return (prefixText + lastText).foregroundStyle(.secondary)
    }

    private var headerCard: some View {
        SaldimaCard {
            VStack(alignment: .leading, spacing: Spacing.s) {
                DatePicker("Statement date", selection: $statementDate, displayedComponents: .date)
                    .font(.saldimaCaption)
                HStack {
                    Text("Starting balance")
                        .font(.saldimaCaption)
                    Spacer()
                    Text(session.formatted(startingBalance))
                        .font(.footnote.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Ending balance")
                        .font(.saldimaCaption)
                    Spacer()
                    TextField("0.00", text: $endingBalanceText)
                        .font(.footnote.monospacedDigit().weight(.semibold))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 140)
                        .accessibilityIdentifier("reconcile.statementBalance")
                }
                Toggle("Include sub-accounts", isOn: $includeSubaccounts)
                    .font(.saldimaCaption)
                    .accessibilityIdentifier("reconcile.includeSubaccounts")
                Button("Enter Interest Payment\u{2026}") { enteringInterest = true }
                    .font(.saldimaCaption.weight(.semibold))
                    .accessibilityIdentifier("reconcile.enterInterest")
            }
        }
        .padding(.horizontal, Spacing.m)
    }

    private func fundsPane(title: String, subtitle: String, rows: [ReconcileRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.saldimaTitle)
                Text(subtitle).font(.saldimaCaption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.s)
            .background(Color(uiColor: .secondarySystemBackground))
            Divider()
            if rows.isEmpty {
                Text("Nothing unreconciled")
                    .font(.saldimaCaption)
                    .foregroundStyle(.secondary)
                    .padding(Spacing.s)
            } else {
                ForEach(rows) { row in
                    paneRow(row)
                    Divider()
                }
            }
            HStack {
                Text("Total").font(.saldimaCaption.weight(.semibold))
                Spacer()
                Text(session.formatted(paneTotal(rows)))
                    .font(.saldimaAmount.weight(.semibold))
            }
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xs)
            .background(Color(uiColor: .secondarySystemBackground))
        }
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: ConcentricRadius.card, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: ConcentricRadius.card, style: .continuous))
    }

    /// Issue 4: the approved mockup's own `.rec-item` is a checkbox-style
    /// square (`.box`, a 6px-radius square that fills solid on check),
    /// never a circle, with its description clamped to two lines
    /// (`-webkit-line-clamp:2`) at a condensed size rather than wrapping
    /// without limit -- which is what the shipped screen actually did
    /// (`SaldimaRow`'s plain, unconstrained `Text(title)`), producing the
    /// 6-8-character-per-line wrapping the owner reported. Built directly
    /// here rather than through `SaldimaRow` so the amount column can be
    /// given a non-negotiable, always-visible width
    /// (`.fixedSize(horizontal: true, ...)`) independent of how long the
    /// description runs -- the real root cause of issue 3's "Funds In and
    /// Funds Out show identical data" report turned out to be this: the
    /// amount (and date) were being pushed out of the visible area by
    /// unlimited text wrap, not a sign-classification bug (verified with
    /// a dedicated regression test in `ReconcileCalculationsTests
    /// .fundsInOutSplitWithIdenticalDescriptions`, which proves
    /// `reconcilePanes` already keeps two same-description, opposite-sign
    /// rows apart correctly).
    private func paneRow(_ row: ReconcileRow) -> some View {
        let selected = selectedSplitsToDelete.contains(row.splitGuid)
        let isOn = isSelectingToDelete ? selected : row.isPrechecked
        return Button {
            if isSelectingToDelete {
                if selected {
                    selectedSplitsToDelete.remove(row.splitGuid)
                } else {
                    selectedSplitsToDelete.insert(row.splitGuid)
                }
            } else {
                toggle(row)
            }
        } label: {
            HStack(alignment: .center, spacing: Spacing.xs) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.body)
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.description)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Text(row.date)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                Text(session.formatted(absMoney(row.value)))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 4)
        .accessibilityIdentifier(
            isSelectingToDelete ? "reconcile.delete.row.\(row.splitGuid.rawValue)" : "reconcile.row.\(row.splitGuid.rawValue)"
        )
    }

    private func toggle(_ row: ReconcileRow) {
        Task {
            await session.setSplitReconcileState(
                transactionGuid: row.transactionGuid,
                splitGuid: row.splitGuid,
                state: row.isPrechecked ? "n" : "c",
                reconcileDate: nil
            )
        }
    }

    private func absMoney(_ value: Money) -> Money {
        value.num < 0 ? value.negated() : value
    }

    private func paneTotal(_ rows: [ReconcileRow]) -> Money {
        rows.filter(\.isPrechecked)
            .map { absMoney($0.value) }
            .reduce(Money.zero) { (try? Money.add($0, $1)) ?? $0 }
    }

    // MARK: Floating dock

    private var reconcileDock: some View {
        SaldimaGlassDock {
            VStack(spacing: Spacing.s) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Reconciled Balance").font(.saldimaCaption).foregroundStyle(.secondary)
                        Text(session.formatted(progress.reconciledBalance)).font(.saldimaAmount.weight(.semibold))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Difference").font(.saldimaCaption).foregroundStyle(.secondary)
                        Text(session.formatted(progress.difference))
                            .font(.saldimaAmountLarge)
                            .foregroundStyle(progress.isBalanced ? .green : .red)
                    }
                }
                HStack(spacing: Spacing.s) {
                    // Issue 5: `.bordered` rendered as a low-contrast
                    // dark-on-dark pill against this floating glass dock.
                    // `.glass` is this app's own existing lower-emphasis
                    // "still legible" convention (already used standalone
                    // in `SupporterCard`) built on real Liquid Glass
                    // material, which guarantees proper contrast the way
                    // a generic `.bordered` fill does not; `.glassProminent`
                    // is already this app's one high-emphasis convention,
                    // used everywhere else a primary action appears.
                    Button("Postpone") { showingPostponeConfirmation = true }
                        .buttonStyle(.glass)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("reconcile.postpone")
                    Button("Finish") { finish() }
                        .buttonStyle(.glassProminent)
                        .frame(maxWidth: .infinity)
                        .disabled(!progress.isBalanced)
                        .accessibilityIdentifier("reconcile.finish")
                }
            }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
    }

    // MARK: Actions

    private func startSelectingToDelete() {
        isSelectingToDelete = true
        selectedSplitsToDelete = []
    }

    private func cancelSelectingToDelete() {
        isSelectingToDelete = false
        selectedSplitsToDelete = []
    }

    /// Actually deletes the underlying posted transactions for every
    /// selected row -- distinct from "Reset" (which never deletes a real
    /// transaction, only this session's reconcile progress). A
    /// transaction can contribute more than one selected split to this
    /// account (rare, but possible), so this dedupes by `transactionGuid`
    /// before deleting, never deleting the same transaction twice.
    private func deleteSelectedTransactions() {
        let transactionGuids = Set(
            candidateRows.filter { selectedSplitsToDelete.contains($0.splitGuid) }.map(\.transactionGuid)
        )
        deleteError = nil
        Task {
            for transactionGuid in transactionGuids {
                let ok = await session.deleteTransaction(transactionGuid)
                if !ok {
                    deleteError = session.lastError ?? "Couldn't delete one or more transactions."
                }
            }
            cancelSelectingToDelete()
        }
    }

    private func finish() {
        guard progress.isBalanced else { return }
        let toReconcile = candidateRows.filter(\.isPrechecked)
        error = nil
        Task {
            for row in toReconcile {
                await session.setSplitReconcileState(
                    transactionGuid: row.transactionGuid,
                    splitGuid: row.splitGuid,
                    state: "y",
                    reconcileDate: statementDate
                )
            }
            // No `dismiss()` -- this is a top-level tab screen now, not a
            // sheet, so there's nowhere to dismiss to. The checklist
            // naturally reflects the now-reconciled splits dropping out
            // of `candidateRows`; the confirmation alert just surfaces
            // that explicitly.
            finishedSplitsCount = toReconcile.count
        }
    }

    /// The bulk undo described in this type's own doc comment: every
    /// currently cleared ("c") candidate goes back to not-reconciled
    /// ("n"), and the statement date/ending balance fields reset to a
    /// blank slate -- all without touching anything already at "y".
    private func resetReconcile() {
        let toReset = candidateRows.filter(\.isPrechecked)
        error = nil
        statementDate = Date()
        endingBalanceText = ""
        Task {
            for row in toReset {
                await session.setSplitReconcileState(
                    transactionGuid: row.transactionGuid,
                    splitGuid: row.splitGuid,
                    state: "n",
                    reconcileDate: nil
                )
            }
        }
    }

    /// The combined layout: the usual header/panes on top (independently
    /// scrollable, fixed height), the actual PDF on the bottom. An even
    /// split is a simple, reasonable default -- the top half already
    /// scrolls on its own if the checklist is long, and so does PDFKit's
    /// own `PDFView` if the statement runs to multiple pages.
    @ViewBuilder
    private func combinedLayout(_ document: PDFDocument) -> some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                mainScrollContent
                    .frame(height: proxy.size.height / 2)
                Divider()
                // A visible border makes clear where the PDF pane starts
                // and ends, and the top-trailing "x" is an explicit,
                // obvious dismiss control for this pane specifically --
                // separate from the whole-screen "Close"/"Done viewing
                // statement" controls above.
                ZStack(alignment: .topTrailing) {
                    PDFStatementPageView(document: document)
                        .frame(height: proxy.size.height / 2)
                        .overlay {
                            RoundedRectangle(cornerRadius: ConcentricRadius.card, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                        }
                        .padding(.horizontal, Spacing.xs)
                        .padding(.top, Spacing.xs)
                    Button {
                        self.pdfDocument = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.55))
                    }
                    .accessibilityLabel("Dismiss statement PDF")
                    .accessibilityIdentifier("reconcile.donePdf.pane")
                    .padding(Spacing.m)
                }
            }
        }
    }

    /// Checked by actual magic bytes (`isPdfData`), never by
    /// `url.pathExtension` -- a picked file's extension doesn't always
    /// say what it actually is.
    private func handlePdfPicked(_ result: Result<[URL], Error>) {
        pdfError = nil
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            pdfError = "Couldn't read that file."
            return
        }
        guard isPdfData(data), let document = PDFDocument(data: data) else {
            pdfError = "That file doesn't look like a PDF."
            return
        }
        pdfDocument = document
    }

    private static func isoDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// A proper, dedicated sheet for Reconcile's "Add transaction" workflow --
/// replacing the old inline mini-form that was crammed into the same
/// `Form` as the reconcile checklist. Also backs "Enter Interest
/// Payment…" (a brand-new action neither this app nor the old form had):
/// same fixed-account-plus-counter-account-and-direction shape, just
/// pre-filled with a description and, when a plausible "...Interest..."
/// income account already exists, that account too -- always just a
/// suggestion the owner can change, never posted without their own
/// confirmation.
///
/// `account` (the account being reconciled) is always the fixed side --
/// never pickable, so there's no way to create a self-referencing or
/// duplicate-account split through this form. The sign convention is
/// `reconcileAddTransactionSplits`'s universal GnuCash one (debit always
/// positive, credit always negative, independent of account type);
/// what's labeled "debit"/"credit" to the owner is
/// `AccountType.debitLabel`/`creditLabel` for `account`'s own type (e.g.
/// "Deposit"/"Withdrawal" for a BANK account).
private struct ReconcileAddTransactionSheet: View {
    let session: BookSession
    let account: Account
    var isInterestPayment: Bool = false

    @Environment(\.dismiss) private var dismiss
    @AppStorage(ThemeKeys.formalDebitCreditLabels) private var useFormalDebitCreditLabels = false
    @State private var date = Date()
    @State private var description: String
    @State private var counterAccount: Guid?
    @State private var amountText = ""
    @State private var isDebit = true
    @State private var error: String?

    init(session: BookSession, account: Account, isInterestPayment: Bool = false) {
        self.session = session
        self.account = account
        self.isInterestPayment = isInterestPayment
        _description = State(initialValue: isInterestPayment ? "Interest" : "")
        _counterAccount = State(initialValue: isInterestPayment ? Self.suggestedInterestAccount(session) : nil)
    }

    private var debitLabel: String {
        useFormalDebitCreditLabels ? "Debit" : AccountType.debitLabel(forRawValue: account.accountType)
    }

    private var creditLabel: String {
        useFormalDebitCreditLabels ? "Credit" : AccountType.creditLabel(forRawValue: account.accountType)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    TextField("Description", text: $description)
                        .accessibilityIdentifier("reconcile.addTransaction.description")
                    Picker("Category", selection: $counterAccount) {
                        Text("Choose").tag(Guid?.none)
                        ForEach(session.accountOptions().filter { $0.guid != account.guid }, id: \.guid) { option in
                            Text(String(repeating: "  ", count: option.depth) + option.name)
                                .tag(Guid?.some(option.guid))
                        }
                    }
                    .accessibilityIdentifier("reconcile.addTransaction.counterAccount")
                    Picker("Direction", selection: $isDebit) {
                        Text(debitLabel).tag(true)
                        Text(creditLabel).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("reconcile.addTransaction.direction")
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("reconcile.addTransaction.amount")
                } footer: {
                    Text(
                        "\(account.name) is fixed as one side; choose the other account, the direction, and the amount. Posts right away -- it shows up in the checklist immediately."
                    )
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle(isInterestPayment ? "Enter Interest Payment" : "Add transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isInterestPayment ? "Enter" : "Add") { submit() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
    }

    private func submit() {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            error = "Enter a description."
            return
        }
        guard let counterAccount else {
            error = "Choose an account."
            return
        }
        let amountTrimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let magnitude = try? Money.parseHalfUp(amountTrimmed, fraction: session.fraction), magnitude != .zero else {
            error = "Enter a non-zero amount."
            return
        }
        let splits = reconcileAddTransactionSplits(
            account: account.guid, counterAccount: counterAccount, magnitude: magnitude, isDebit: isDebit
        )
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let dateString = formatter.string(from: date)
        Task {
            if await session.post(dateString: dateString, description: trimmed, splits: splits) {
                dismiss()
            } else {
                error = session.lastError
            }
        }
    }

    private static func suggestedInterestAccount(_ session: BookSession) -> Guid? {
        session.accountOptions().first { $0.name.localizedCaseInsensitiveContains("interest") }?.guid
    }
}

#Preview {
    NavigationStack {
        ReconcileView(
            session: BookSession(),
            account: Account(
                guid: Guid(String(repeating: "1", count: 32))!,
                name: "Checking",
                accountType: "BANK",
                parentGuid: nil,
                hidden: false,
                placeholder: false
            ),
            onChangeAccount: {}
        )
    }
}
