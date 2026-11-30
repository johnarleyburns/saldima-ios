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
    @State private var addSplitAccounts: [Guid?] = [nil, nil]
    @State private var addSplitAmounts: [String] = ["", ""]
    @State private var addError: String?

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
                    Button("Close") { dismiss() }
                }
                if pdfDocument == nil {
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Import statement\u{2026}") { importingStatement = true }
                            .accessibilityIdentifier("reconcile.importStatement")
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("View statement (PDF)\u{2026}") { showPdfPicker = true }
                            .accessibilityIdentifier("reconcile.viewPdf")
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Reset", role: .destructive) { confirmingReset = true }
                            .accessibilityIdentifier("reconcile.reset")
                    }
                } else {
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Done viewing statement") { self.pdfDocument = nil }
                            .accessibilityIdentifier("reconcile.donePdf")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish reconciling") { finish() }
                        .buttonStyle(.glassProminent)
                        .disabled(rows.isEmpty)
                }
            }
            .sheet(isPresented: $importingStatement) {
                ImportStatementView(session: session, account: account)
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
        Button {
            Task {
                await session.setSplitReconcileState(
                    transactionGuid: row.transactionGuid,
                    splitGuid: row.splitGuid,
                    state: row.checked ? "n" : "c",
                    reconcileDate: nil
                )
            }
        } label: {
            HStack {
                Image(systemName: row.checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(row.checked ? Color.accentColor : .secondary)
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
                PDFStatementPageView(document: document)
                    .frame(height: proxy.size.height / 2)
            }
        }
    }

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
            ForEach(0..<2, id: \.self) { index in
                Picker("Account", selection: $addSplitAccounts[index]) {
                    Text("Choose").tag(Guid?.none)
                    ForEach(session.accountOptions(), id: \.guid) { option in
                        Text(String(repeating: "  ", count: option.depth) + option.name)
                            .tag(Guid?.some(option.guid))
                    }
                }
                TextField("Amount", text: $addSplitAmounts[index])
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("reconcile.addTransaction.split.\(index).amount")
            }
            if let addError {
                Text(addError).foregroundStyle(.red).font(.footnote)
            }
            Button("Add transaction") { addTransaction() }
                .accessibilityIdentifier("reconcile.addTransaction.submit")
        } header: {
            Text("Add transaction")
        } footer: {
            Text(
                "Posts right away, the same as Register's own \u{201c}New transaction.\u{201d} It shows up in the checklist above immediately."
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

    /// Validation reused as-is from Register's `NewTransactionSheet`
    /// (`RegisterView.swift`): a non-empty description, each split needs
    /// an account and a non-zero amount, parsed with the same
    /// `Money.parseHalfUp`. The actual balance-to-zero and date checks
    /// live in -- and are already tested at -- `BookStore.post`, reached
    /// the same way Register's own quick-add does, through
    /// `session.post(dateString:description:splits:)`.
    private func addTransaction() {
        let trimmed = addDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            addError = "Enter a description."
            return
        }
        var splits: [(account: Guid, amount: Money)] = []
        for index in 0..<2 {
            let splitAccount = addSplitAccounts[index]
            let text = addSplitAmounts[index].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let splitAccount, let value = try? Money.parseHalfUp(text, fraction: 100), value != .zero else {
                addError = "Fill in both splits: an account and a non-zero amount."
                return
            }
            splits.append((account: splitAccount, amount: value))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let dateString = formatter.string(from: addDate)
        Task {
            if await session.post(dateString: dateString, description: trimmed, splits: splits) {
                addDescription = ""
                addSplitAccounts = [nil, nil]
                addSplitAmounts = ["", ""]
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
