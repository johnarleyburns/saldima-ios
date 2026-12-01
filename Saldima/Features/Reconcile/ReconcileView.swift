// SPDX-License-Identifier: AGPL-3.0-only
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

import SaldimaCore

/// Desktop GnuCash's Reconcile window: check off every split that appears
/// on a bank or credit card statement, then finish once the cleared total
/// matches the statement's ending balance. Distinct from bank
/// integration/auto-feeds (this app does none of that) -- this only
/// records what the owner checked off by hand.
///
/// A checked-off ("c"/cleared) split is persisted immediately on tap, not
/// only once "Finish reconciling" succeeds -- so an abandoned attempt (the
/// wrong statement balance typed in, say) leaves those splits cleared
/// indefinitely: every future visit to this screen still shows them
/// checked, with the only way back a tedious one-by-one un-tap. "Reset"
/// below is the bulk undo for exactly that stuck state. It never touches
/// a split already at "y" (reconciled): that only happens once "Finish
/// reconciling" has actually succeeded, and desktop GnuCash treats
/// reconciled as a closer-to-final state than this app undoes from here.
///
/// "View statement (PDF)…" replaces the old text-extraction/regex PDF
/// line-parsing heuristic (removed -- it only ever surfaced a single row
/// on a real statement). Once a PDF is picked, this same screen switches
/// into a combined layout: the usual fields/checklist plus a small "Add
/// transaction" mini-form on top, the actual PDF rendered (via PDFKit's
/// `PDFView`, wrapped as `PDFStatementPageView`) on the bottom -- reading
/// a line off the statement and typing it in both happen in one place,
/// and a newly-posted transaction shows up in the checklist right away.
/// The PDF is never saved or attached to the book; it's a transient
/// viewing aid for this session only, same as any other file-picker
/// selection.
struct ReconcileView: View {
    let session: BookSession
    let account: Account

    @Environment(\.dismiss) private var dismiss
    @AppStorage(ThemeKeys.formalDebitCreditLabels) private var useFormalDebitCreditLabels = false
    @State private var statementDate = Date()
    @State private var statementBalanceText = ""
    @State private var error: String?
    @State private var importingStatement = false
    @State private var confirmingReset = false

    @State private var showPdfPicker = false
    @State private var pdfDocument: PDFDocument?
    @State private var pdfError: String?

    @State private var addDate = Date()
    @State private var addDescription = ""
    @State private var addCounterAccount: Guid?
    @State private var addAmountText = ""
    @State private var addIsDebit = true
    @State private var addError: String?

    /// "Select and delete…": distinct from "Reset" (which only ever
    /// clears this session's reconcile progress) -- this actually
    /// removes the underlying posted transactions, so it's gated by its
    /// own explicit confirmation.
    @State private var isSelectingToDelete = false
    @State private var selectedSplitsToDelete: Set<Guid> = []
    @State private var confirmingDelete = false
    @State private var deleteError: String?

    private struct Row: Identifiable {
        let transactionGuid: Guid
        let splitGuid: Guid
        let date: String
        let description: String
        let value: Money
        let checked: Bool
        var id: Guid { splitGuid }
    }

    private var rows: [Row] {
        session.transactions
            .flatMap { transaction in
                transaction.splits.compactMap { split -> Row? in
                    guard split.accountGuid == account.guid,
                          split.reconcileState != "y",
                          let splitGuid = split.guid
                    else {
                        return nil
                    }
                    return Row(
                        transactionGuid: transaction.guid,
                        splitGuid: splitGuid,
                        date: transaction.date,
                        description: transaction.description,
                        value: split.value,
                        checked: split.reconcileState == "c"
                    )
                }
            }
            .sorted { $0.date < $1.date }
    }

    private var clearedTotal: Money {
        rows.filter(\.checked).reduce(Money.zero) { sum, row in
            (try? Money.add(sum, row.value)) ?? sum
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let pdfDocument {
                    combinedLayout(pdfDocument)
                } else {
                    Form {
                        reconcileSections
                    }
                }
            }
            .navigationTitle("Reconcile \(account.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isSelectingToDelete {
                        Button("Cancel") { cancelSelectingToDelete() }
                            .accessibilityIdentifier("reconcile.delete.cancel")
                    } else {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("reconcile.close")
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
                    } else {
                        if pdfDocument != nil {
                            Button("Done viewing statement") { self.pdfDocument = nil }
                                .accessibilityIdentifier("reconcile.donePdf")
                        } else {
                            Menu {
                                Button("Import statement\u{2026}") { importingStatement = true }
                                    .accessibilityIdentifier("reconcile.importStatement")
                                Button("View statement (PDF)\u{2026}") { showPdfPicker = true }
                                    .accessibilityIdentifier("reconcile.viewPdf")
                                Button("Select and delete\u{2026}") { startSelectingToDelete() }
                                    .accessibilityIdentifier("reconcile.selectAndDelete")
                                    .disabled(rows.isEmpty)
                                Button("Reset", role: .destructive) { confirmingReset = true }
                                    .accessibilityIdentifier("reconcile.reset")
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel("More options")
                            .accessibilityIdentifier("reconcile.more")
                        }
                        Button {
                            finish()
                        } label: {
                            Image(systemName: "checkmark")
                        }
                        .accessibilityLabel("Finish reconciling")
                        .accessibilityIdentifier("reconcile.finish")
                        .buttonStyle(.glassProminent)
                        .disabled(rows.isEmpty)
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
                            statementBalanceText = extractedBalance
                        }
                    }
                )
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
                    "Un-checks every transaction cleared in this session that hasn't been finished yet, and clears the statement date and balance fields. Already-reconciled transactions aren't affected."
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
        }
    }

    @ViewBuilder
    private var reconcileSections: some View {
        Section {
            DatePicker("Statement date", selection: $statementDate, displayedComponents: .date)
            TextField("Statement ending balance", text: $statementBalanceText)
                .accessibilityIdentifier("reconcile.statementBalance")
        } footer: {
            Text(
                "Check off every transaction that appears on your statement. The cleared total must match the statement's ending balance before you can finish."
            )
        }
        Section {
            HStack {
                Text("Cleared total so far")
                Spacer()
                Text(session.formatted(clearedTotal))
                    .foregroundStyle(.secondary)
            }
        }
        if rows.isEmpty {
            Section {
                Text("Nothing left to reconcile.")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(rows) { row in
                    rowButton(row)
                }
            }
        }
        if let error {
            Section {
                Text(error).foregroundStyle(.red)
            }
        }
        if let pdfError {
            Section {
                Text(pdfError).foregroundStyle(.red)
            }
        }
    }

    private func rowButton(_ row: Row) -> some View {
        let selected = selectedSplitsToDelete.contains(row.splitGuid)
        return Button {
            if isSelectingToDelete {
                if selected {
                    selectedSplitsToDelete.remove(row.splitGuid)
                } else {
                    selectedSplitsToDelete.insert(row.splitGuid)
                }
            } else {
                Task {
                    await session.setSplitReconcileState(
                        transactionGuid: row.transactionGuid,
                        splitGuid: row.splitGuid,
                        state: row.checked ? "n" : "c",
                        reconcileDate: nil
                    )
                }
            }
        } label: {
            HStack {
                if isSelectingToDelete {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                } else {
                    Image(systemName: row.checked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(row.checked ? Color.accentColor : .secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.description)
                    Text(row.date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(session.formatted(row.value))
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityIdentifier(isSelectingToDelete ? "reconcile.delete.row.\(row.splitGuid)" : "reconcile.row.\(row.splitGuid)")
    }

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
            rows.filter { selectedSplitsToDelete.contains($0.splitGuid) }.map(\.transactionGuid)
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

    /// The combined layout: the usual Reconcile fields/checklist plus the
    /// "Add transaction" mini-form on top (independently scrollable, fixed
    /// height), the actual PDF on the bottom. An even split is a simple,
    /// reasonable default -- the top half already scrolls on its own if the
    /// checklist is long, and so does PDFKit's own `PDFView` if the
    /// statement runs to multiple pages.
    @ViewBuilder
    private func combinedLayout(_ document: PDFDocument) -> some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Form {
                    reconcileSections
                    addTransactionSection
                }
                .frame(height: proxy.size.height / 2)
                Divider()
                // A visible border makes clear where the PDF pane starts
                // and ends (it previously had none), and the top-trailing
                // "x" is an explicit, obvious dismiss control for this
                // pane specifically -- separate from the whole-screen
                // "Close"/"Done viewing statement" controls above.
                ZStack(alignment: .topTrailing) {
                    PDFStatementPageView(document: document)
                        .frame(height: proxy.size.height / 2)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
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
                    .padding(12)
                }
            }
        }
    }

    /// The register label for the direction that *increases* `account`'s
    /// own raw balance (always a positive split value) -- desktop
    /// GnuCash's per-account-type word (e.g. "Deposit" for a BANK
    /// account), or the literal "Debit" if the owner's "Use formal
    /// Debit/Credit labels" setting is on.
    private var addDebitLabel: String {
        useFormalDebitCreditLabels ? "Debit" : AccountType.debitLabel(forRawValue: account.accountType)
    }

    /// Same as `addDebitLabel`, for the decreasing (negative split
    /// value) direction.
    private var addCreditLabel: String {
        useFormalDebitCreditLabels ? "Credit" : AccountType.creditLabel(forRawValue: account.accountType)
    }

    /// Redesigned so `account` (the account being reconciled) is always
    /// implicit/fixed rather than a pickable field: the old form let the
    /// same account be chosen in both of its two independent pickers --
    /// including the account being reconciled itself -- producing a
    /// self-referencing or duplicate-account split. Now there's exactly
    /// one counter-account picker (which excludes `account`) and one
    /// amount field, plus a direction control labeled with this
    /// account type's own real debit/credit words.
    @ViewBuilder
    private var addTransactionSection: some View {
        // Three explicit closures (content/header/footer), not the
        // `Section("title") { } footer: { }` shorthand used by this
        // app's title-only sections elsewhere: that combination doesn't
        // type-infer here (confirmed only by the real Xcode compile, not
        // `swift test` on Linux -- `Section`'s title+footer overload set
        // doesn't cover this shape), so the fully explicit form is used
        // instead, matching the no-title `content`/`footer` form this
        // same file already used before this change.
        Section {
            DatePicker("Date", selection: $addDate, displayedComponents: .date)
            TextField("Description", text: $addDescription)
                .accessibilityIdentifier("reconcile.addTransaction.description")
            Picker("Category", selection: $addCounterAccount) {
                Text("Choose").tag(Guid?.none)
                ForEach(session.accountOptions().filter { $0.guid != account.guid }, id: \.guid) { option in
                    Text(String(repeating: "  ", count: option.depth) + option.name)
                        .tag(Guid?.some(option.guid))
                }
            }
            .accessibilityIdentifier("reconcile.addTransaction.counterAccount")
            Picker("Direction", selection: $addIsDebit) {
                Text(addDebitLabel).tag(true)
                Text(addCreditLabel).tag(false)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("reconcile.addTransaction.direction")
            TextField("Amount", text: $addAmountText)
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("reconcile.addTransaction.amount")
            if let addError {
                Text(addError).foregroundStyle(.red).font(.footnote)
            }
            Button("Add transaction") { addTransaction() }
                .accessibilityIdentifier("reconcile.addTransaction.submit")
        } header: {
            Text("Add transaction")
        } footer: {
            Text(
                "\(account.name) is fixed as one side; choose the other account, the direction, and the amount. Posts right away -- it shows up in the checklist above immediately."
            )
        }
    }

    private func finish() {
        guard let target = try? Money.parse(statementBalanceText, fraction: 100) else {
            error = "Enter amounts like 1234.56 or -1234.56."
            return
        }
        guard (try? Money.subtract(clearedTotal, target)) == .zero else {
            error =
                "Not balanced yet: cleared total is \(session.formatted(clearedTotal)), statement balance is \(session.formatted(target))."
            return
        }
        error = nil
        let toReconcile = rows.filter(\.checked)
        Task {
            for row in toReconcile {
                await session.setSplitReconcileState(
                    transactionGuid: row.transactionGuid,
                    splitGuid: row.splitGuid,
                    state: "y",
                    reconcileDate: statementDate
                )
            }
            dismiss()
        }
    }

    /// The bulk undo described in this type's own doc comment: every
    /// currently cleared ("c") split goes back to not-reconciled ("n"),
    /// and the statement date/balance fields reset to a blank slate --
    /// all without touching anything already at "y" (reconciled).
    private func resetReconcile() {
        let toReset = rows.filter(\.checked)
        error = nil
        statementDate = Date()
        statementBalanceText = ""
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

    /// Checked by actual magic bytes (`isPdfData`), never by
    /// `url.pathExtension` -- the same real-world lesson as
    /// `ImportStatementView.handlePicked`'s own guard: a picked file's
    /// extension doesn't always say what it actually is.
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

    /// `account` is always the fixed side -- never pickable, so there's
    /// no way to create a self-referencing or duplicate-account split
    /// through this form any more. Validates a description, a chosen
    /// counter-account, and a non-zero amount, then builds the two
    /// signed splits with the portable, tested
    /// `reconcileAddTransactionSplits` (the sign convention lives there,
    /// not here). The actual balance-to-zero and date checks still live
    /// in -- and are already tested at -- `BookStore.post`, reached the
    /// same way Register's own quick-add does, through
    /// `session.post(dateString:description:splits:)`.
    private func addTransaction() {
        let trimmed = addDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            addError = "Enter a description."
            return
        }
        guard let counterAccount = addCounterAccount else {
            addError = "Choose an account."
            return
        }
        let amountText = addAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let magnitude = try? Money.parseHalfUp(amountText, fraction: 100), magnitude != .zero else {
            addError = "Enter a non-zero amount."
            return
        }
        let splits = reconcileAddTransactionSplits(
            account: account.guid, counterAccount: counterAccount, magnitude: magnitude, isDebit: addIsDebit
        )
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let dateString = formatter.string(from: addDate)
        Task {
            if await session.post(dateString: dateString, description: trimmed, splits: splits) {
                addDescription = ""
                addCounterAccount = nil
                addAmountText = ""
                addIsDebit = true
                addError = nil
            } else {
                addError = session.lastError
            }
        }
    }
}

#Preview {
    ReconcileView(
        session: BookSession(),
        account: Account(
            guid: Guid(String(repeating: "1", count: 32))!,
            name: "Checking",
            accountType: "BANK",
            parentGuid: nil,
            hidden: false,
            placeholder: false
        )
    )
}
