// SPDX-License-Identifier: AGPL-3.0-only
import PhotosUI
import SwiftUI
import UIKit

import SaldimaCore

/// Capture a receipt, post the expense it documents, and keep the two
/// linked -- GnuCash's own "Associate File/Location", not a Saldima-only
/// bolt-on. `BookSession.postReceiptExpense` does the posting; this view
/// is just the camera roll picker and the quick expense form.
struct ReceiptsView: View {
    let session: BookSession
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickedImageData: Data?
    /// Owner's explicit override of the original design (which matched
    /// the mockup's own footer text verbatim): tapping a receipt now
    /// presents this detail sheet (image, amount, date, linked account)
    /// instead of pushing straight to the register -- `ReceiptDetailSheet`
    /// below still offers a button to jump to the register from there.
    @State private var selectedReceipt: StoredTransaction?
    /// Item 3's bulk export, scoped to just the receipt images shown
    /// here (not statement files) -- same real-Share-Sheet mechanism
    /// Audits' own bulk ZIP export uses (`ZipShareExport.swift`), not a
    /// `.fileExporter` save dialog.
    @State private var zipShareURL: ShareURL?
    @State private var buildError: String?

    private var receiptTransactions: [StoredTransaction] {
        session.transactions.filter { $0.docLink != nil }
    }

    /// Every account, flattened and keyed by guid -- for resolving each
    /// receipt's own linked account below (`paymentAccount(for:)`).
    private var accountsByGuid: [Guid: Account] {
        func walk(_ nodes: [Account], into dict: inout [Guid: Account]) {
            for node in nodes {
                dict[node.guid] = node
                walk(node.children, into: &dict)
            }
        }
        var dict: [Guid: Account] = [:]
        walk(session.accounts, into: &dict)
        return dict
    }

    /// The approved mockup's own footer text (`data-panel="receipts"`
    /// line 751): "Each receipt is attached to the Checking Account
    /// split it documents. Tap one to open that row in the register."
    /// That tap-through was missing from the shipped app entirely --
    /// the linkage exists in the data (`StoredTransaction.docLink`
    /// pairs with a real posted split) but nothing surfaced it. This
    /// resolves the *funding* account of the receipt's two-leg posting
    /// (`BookSession.postReceiptExpense` always debits the expense leg
    /// positive and credits this one negative) -- GnuCash's own
    /// convention for "the account this payment came out of", matching
    /// the mockup's "Checking Account" example. `nil` only for a
    /// receipt transaction with more or fewer than the usual two splits
    /// (this screen's own posting flow never creates one), or whose
    /// linked account has since been deleted.
    private func paymentAccount(for transaction: StoredTransaction) -> Account? {
        guard let split = transaction.splits.first(where: { $0.value.num < 0 }) else { return nil }
        return accountsByGuid[split.accountGuid]
    }

    /// Mockup line 747 (`data-panel="receipts"`, `<div class="sub"
    /// id="rcpt-sub">`), populated by the mockup's own script at line
    /// 1614 as "N receipts \u{b7} Checking Account" -- generalized here
    /// to a plain count, since this screen (unlike the mockup's fixed
    /// sample data) isn't scoped to one account. Empty when there's
    /// nothing to count, matching `AccountsView`'s own
    /// `.navigationSubtitle` precedent for an inapplicable subtitle.
    private var receiptSummary: String {
        switch receiptTransactions.count {
        case 0: ""
        case 1: "1 receipt"
        default: "\(receiptTransactions.count) receipts"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if receiptTransactions.isEmpty {
                    ContentUnavailableView {
                        Label("No receipts", systemImage: "doc.viewfinder")
                    } description: {
                        Text("Capture a receipt to post the expense it documents.")
                    } actions: {
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Text("Add receipt")
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(!session.isOpen)
                    }
                } else {
                    List {
                        // No "Linked to transactions" header here on
                        // purpose: that section-label row (PR #121, to
                        // match the mockup) turned out not to be helpful
                        // on a real device (explicit owner correction) --
                        // removed from both here and the mockup itself.
                        Section {
                            ForEach(receiptTransactions) { transaction in
                                Button {
                                    selectedReceipt = transaction
                                } label: {
                                    ReceiptRow(session: session, transaction: transaction)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("receipts.row.\(transaction.guid.rawValue)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Receipts")
            .navigationSubtitle(receiptSummary)
            .toolbar {
                if session.isOpen {
                    ToolbarItemGroup(placement: .primaryAction) {
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Label("Add receipt", systemImage: "plus")
                        }
                        .accessibilityIdentifier("receipts.add")
                        Button {
                            exportAllAsZip()
                        } label: {
                            Label("Export all as ZIP\u{2026}", systemImage: "square.and.arrow.up.on.square")
                        }
                        .accessibilityIdentifier("receipts.exportAllZip")
                        .disabled(receiptTransactions.isEmpty)
                    }
                }
            }
            .onChange(of: pickerItem) {
                Task {
                    if let item = pickerItem, let data = try? await item.loadTransferable(type: Data.self) {
                        pickedImageData = data
                    }
                    pickerItem = nil
                }
            }
            .sheet(item: Binding(
                get: { pickedImageData.map { ReceiptImage(data: $0) } },
                set: { pickedImageData = $0?.data }
            )) { picked in
                NewReceiptExpenseSheet(session: session, imageData: picked.data)
            }
            .sheet(item: $selectedReceipt) { transaction in
                ReceiptDetailSheet(
                    session: session,
                    transaction: transaction,
                    paymentAccount: paymentAccount(for: transaction)
                )
            }
            .sheet(item: $zipShareURL) { share in
                ActivityShareSheet(items: [share.url])
            }
            .alert(
                "Couldn't build export",
                isPresented: Binding(
                    get: { buildError != nil },
                    set: { isPresented in if !isPresented { buildError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { buildError = nil }
            } message: {
                Text(buildError ?? "")
            }
        }
    }

    /// Scoped to just the receipt images shown on this screen -- never
    /// statement files, which are Audits' own concern -- but reuses
    /// Audits' exact zip-building/Share-Sheet mechanism
    /// (`ZipShareExport.swift`) rather than a second, parallel
    /// implementation.
    private func exportAllAsZip() {
        var zipEntries: [ZipArchiveWriter.Entry] = []
        for transaction in receiptTransactions {
            guard let docLink = transaction.docLink,
                  let bytes = session.receiptImageData(docLink)
            else { continue }
            let base = "\(transaction.description)-\(String(transaction.date.prefix(10)))"
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            let name = base.isEmpty ? "receipt" : String(base.prefix(80))
            zipEntries.append(ZipArchiveWriter.Entry(name: "Receipts/\(name).jpg", data: bytes))
        }
        guard let url = ZipShareExport.writeTempZip(
            entries: zipEntries,
            filename: "Saldima-receipts-\(ZipShareExport.isoDateStamp()).zip"
        ) else {
            buildError = "Nothing to export."
            return
        }
        zipShareURL = ShareURL(url: url)
    }
}

private struct ReceiptImage: Identifiable {
    let data: Data
    var id: Int { data.hashValue }
}

private struct ReceiptRow: View {
    let session: BookSession
    let transaction: StoredTransaction

    private var thumbnail: Image {
        guard let docLink = transaction.docLink,
              let data = session.receiptImageData(docLink),
              let uiImage = UIImage(data: data)
        else {
            return Image(systemName: "doc.viewfinder")
        }
        return Image(uiImage: uiImage)
    }

    /// The expense leg's (positive, debit) amount, for a quick glance.
    private var amount: Money {
        transaction.splits.first { $0.value.num > 0 }?.value ?? .zero
    }

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.description)
                    .font(.body)
                Text(String(transaction.date.prefix(10)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(session.formatted(amount))
                .font(.subheadline.monospacedDigit())
        }
        .padding(.vertical, 2)
    }
}

/// The owner's explicit override of this screen's original tap behavior:
/// shows the receipt's own image, amount, date, and linked account/
/// transaction info, with a button to jump to the register from here
/// instead of that being the primary tap action.
private struct ReceiptDetailSheet: View {
    let session: BookSession
    let transaction: StoredTransaction
    let paymentAccount: Account?

    @Environment(\.dismiss) private var dismiss
    @State private var showingRegister = false

    private var image: UIImage? {
        guard let docLink = transaction.docLink,
              let data = session.receiptImageData(docLink)
        else { return nil }
        return UIImage(data: data)
    }

    /// The expense leg's (positive, debit) amount, matching `ReceiptRow`'s
    /// own convention.
    private var amount: Money {
        transaction.splits.first { $0.value.num > 0 }?.value ?? .zero
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    } else {
                        ContentUnavailableView(
                            "No image",
                            systemImage: "doc.viewfinder"
                        )
                        .frame(maxWidth: .infinity, minHeight: 160)
                    }

                    SaldimaCard {
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            LabeledContent("Description", value: transaction.description)
                            LabeledContent("Amount", value: session.formatted(amount))
                            LabeledContent("Date", value: String(transaction.date.prefix(10)))
                            if let paymentAccount {
                                LabeledContent("Paid from", value: paymentAccount.name)
                            }
                        }
                    }

                    if let paymentAccount {
                        Button {
                            showingRegister = true
                        } label: {
                            Label("Open in register", systemImage: "list.bullet.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("receipts.detail.openRegister")
                    }
                }
                .padding(Spacing.m)
            }
            .navigationTitle("Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingRegister) {
                if let paymentAccount {
                    NavigationStack {
                        RegisterView(session: session, account: paymentAccount)
                    }
                }
            }
        }
    }
}

private struct NewReceiptExpenseSheet: View {
    let session: BookSession
    let imageData: Data

    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var description = ""
    @State private var amount = ""
    @State private var expenseAccount: Guid?
    @State private var paymentAccount: Guid?
    @State private var localError: String?
    /// Backs "New expense account…" below: the owner found the Expense
    /// account picker a dead end whenever the right account didn't
    /// exist yet, with no way to create one without leaving this sheet.
    /// Presents the same `AccountEditor` `AccountsView`'s own "Add
    /// account" uses (not a second, parallel creation flow), pre-set to
    /// Expense, and selects the freshly created account the moment it's
    /// saved.
    @State private var creatingExpenseAccount = false

    private var expenseAccountOptions: [(guid: Guid, name: String, depth: Int)] {
        filteredAccountOptions(in: session.accounts, types: ["EXPENSE"])
    }

    private var paymentAccountOptions: [(guid: Guid, name: String, depth: Int)] {
        filteredAccountOptions(in: session.accounts, types: ["ASSET", "BANK", "CASH", "CREDIT", "LIABILITY"])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let uiImage = UIImage(data: imageData) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .frame(maxWidth: .infinity)
                    }
                }
                Section {
                    TextField("Description", text: $description)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    TextField("Amount", text: $amount)
                        .keyboardType(.decimalPad)
                    Picker("Expense account", selection: $expenseAccount) {
                        Text("Choose").tag(Guid?.none)
                        ForEach(expenseAccountOptions, id: \.guid) { option in
                            Text(String(repeating: "  ", count: option.depth) + option.name)
                                .tag(Guid?.some(option.guid))
                        }
                    }
                    Button {
                        creatingExpenseAccount = true
                    } label: {
                        Label("New expense account\u{2026}", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("receipts.newExpenseAccount")
                    Picker("Paid from", selection: $paymentAccount) {
                        Text("Choose").tag(Guid?.none)
                        ForEach(paymentAccountOptions, id: \.guid) { option in
                            Text(String(repeating: "  ", count: option.depth) + option.name)
                                .tag(Guid?.some(option.guid))
                        }
                    }
                }
                if let localError {
                    Text(localError).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("New expense")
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
            .sheet(isPresented: $creatingExpenseAccount) {
                AccountEditor(
                    session: session,
                    editing: nil,
                    accounts: session.accounts,
                    defaultType: .expense
                ) { guid in
                    expenseAccount = guid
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
        guard let expenseAccount, let paymentAccount else {
            localError = "Choose both accounts."
            return
        }
        guard let value = try? Money.parseHalfUp(amount, fraction: 100), value != .zero, value.num > 0 else {
            localError = "Enter an amount like 42.00."
            return
        }
        Task {
            if await session.postReceiptExpense(
                date: date,
                description: trimmed,
                amount: value,
                expenseAccount: expenseAccount,
                paymentAccount: paymentAccount,
                imageData: imageData
            ) {
                dismiss()
            } else {
                localError = session.lastError
            }
        }
    }
}

private func filteredAccountOptions(
    in nodes: [Account],
    types: Set<String>,
    depth: Int = 0
) -> [(guid: Guid, name: String, depth: Int)] {
    var rows: [(Guid, String, Int)] = []
    for node in nodes {
        if types.contains(node.accountType) && !node.placeholder {
            rows.append((node.guid, node.name, depth))
        }
        rows += filteredAccountOptions(in: node.children, types: types, depth: depth + 1)
    }
    return rows
}

#Preview {
    ReceiptsView(session: BookSession())
}
