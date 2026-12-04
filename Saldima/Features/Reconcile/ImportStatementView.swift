// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

import SaldimaCore

/// QIF/OFX/CSV statement import (and, for a linked bank account, a
/// SimpleFIN "Sync now", and "Process Statement with Local AI" for a
/// PDF): pick a file, sync a link, or extract a PDF on-device, review a
/// parsed preview (a default-account picker, a per-category account
/// picker, a possible-duplicate flag with a per-row include/exclude
/// toggle), then post one balanced transaction per included row via the
/// ported `planImport`. Ported semantics from the web track's
/// `packages/importers`; the SimpleFIN mapper
/// (`SaldimaCore/ImportSimplefin.swift`) and the local-AI mapper
/// (`SaldimaCore/ImportLocalAI.swift`) have no web equivalent to port,
/// since web's own importer never needed to fetch SimpleFIN or run an
/// on-device model directly. Both are always a user tap here -- never
/// automatic or backgrounded. A PDF picked here for "Process Statement
/// with Local AI" never goes through the text-based `parseImportFile`
/// path at all -- the old regex line-parsing heuristic over extracted PDF
/// text was tried and removed (it only ever surfaced one row on a real
/// statement); `ReconcileView`'s "View statement (PDF)…" is the
/// guaranteed-working manual fallback, offered directly from every
/// "local AI isn't available" message below.
struct ImportStatementView: View {
    let session: BookSession
    let account: Account
    let statementExtractor: any StatementExtractor
    /// Called once, right when a Local AI extraction succeeds, with
    /// whatever statement date/ending balance it found (either may be
    /// `nil` if that page never showed it) -- `ReconcileView` uses this
    /// to pre-fill its own "Statement date"/"Statement ending balance"
    /// fields, independent of which extracted transaction rows the user
    /// goes on to include or exclude below.
    var onStatementInfoExtracted: ((Date?, String?) -> Void)?

    init(
        session: BookSession,
        account: Account,
        statementExtractor: any StatementExtractor = OnDeviceStatementExtractor(),
        onStatementInfoExtracted: ((Date?, String?) -> Void)? = nil
    ) {
        self.session = session
        self.account = account
        self.statementExtractor = statementExtractor
        self.onStatementInfoExtracted = onStatementInfoExtracted
    }

    @Environment(\.dismiss) private var dismiss

    @State private var bankLinkManager = BankLinkManager()
    @State private var syncingLinkId: String?
    /// Backs the new "Connect a bank account" row below -- shown only when
    /// `linkedBankLinks` is empty, so this account has no existing
    /// `BankLink` yet. Shares `bankLinkManager` with the sheet it presents
    /// (`LinkBankAccountView`), so a successful link is reflected back into
    /// `linkedBankLinks` the moment the sheet dismisses, landing this
    /// screen in its own now-linked "Sync now" state -- no separate
    /// "refresh" step needed, since `BankLinkManager` is `@Observable`.
    @State private var linkingBankAccount = false
    @State private var showFilePicker = false
    @State private var fileName = ""
    @State private var parsed: ImportResult?
    @State private var parseError: String?
    // This is the *uncategorized rows' counter account*: a genuinely
    // different account from `account` (always fixed as
    // `targetAccountGuid` in `commit()`, never re-asked anywhere in this
    // screen) -- it's the other side of any row whose category isn't
    // mapped below. An earlier version of this screen deliberately left
    // this `nil`, to avoid quietly posting a self-referencing, net-zero
    // "wash" pair of splits for any uncategorized row. The owner's own
    // explicit instruction overrides that: pre-fill this to `account`
    // itself on every parse (see `applyParsed` below) -- still editable,
    // never locked -- because in practice almost every uncategorized row
    // really does belong against the account being reconciled, and
    // re-picking the same account by hand on every single import was the
    // real friction being reported. The wash-transaction risk this
    // reverses is real and was a deliberate tradeoff either way; it's
    // flagged here, not silently dropped.
    @State private var defaultAccountGuid: Guid?
    @State private var categoryAccountGuids: [String: Guid] = [:]
    @State private var excludedIndices: Set<Int> = []
    @State private var isCommitting = false
    @State private var commitError: String?

    // MARK: - Statement review (Beginning Balance / Ending Balance /
    // Statement Date), plus the Statement record created from them on
    // commit -- see `commit()` and `BookSession.createStatement`.

    /// Defaults to today; overwritten by `reportExtractedStatementInfo`
    /// once a Local AI extraction reports a real statement date, still
    /// freely editable either way. Used as the new `Statement` record's
    /// `periodEnd` on commit.
    @State private var reviewStatementDate = Date()
    /// Free text, parsed with `Money.parse` the same way
    /// `ReconcileView`'s own `endingBalanceText` already is -- blank
    /// parses as zero. Populated from extraction when Local AI reports a
    /// beginning/"Previous Balance" figure; always empty for every other
    /// import source, since none of them extract one, but still editable
    /// here before commit.
    @State private var reviewBeginningBalanceText = ""
    @State private var reviewEndingBalanceText = ""
    /// Both checked by default, per the owner's own explicit instruction:
    /// a cover/summary page's balance-summary lines are exactly the text
    /// that gets misparsed as a transaction row, so by default neither
    /// the first nor the last PDF page is ever asked for transaction line
    /// items at all -- only this page's own statement date/beginning
    /// balance/ending balance. Read only by `handleAiPdfPicked`, which
    /// threads them into `StatementExtractor.extractStatement`'s
    /// `metadataOnlyPages`.
    @State private var noTransactionsOnFirstPage = true
    @State private var noTransactionsOnLastPage = true

    @State private var showAiPdfPicker = false
    @State private var isExtractingWithAi = false
    /// Set alongside `parsed` whenever the review screen has a source PDF
    /// to show (today, only the "Process Statement with Local AI" path --
    /// see `importSourceHasPdfToReview`); `nil` for every other import
    /// path, including when `parsed` itself is non-`nil`. Held separately
    /// from `parsed.source` rather than re-deriving it, since the PDF
    /// itself (unlike `ImportResult`) was never part of `SaldimaCore` --
    /// it's read straight from the picked file by `handleAiPdfPicked`,
    /// the same `PDFDocument` `ReconcileView`'s own "View statement
    /// (PDF)…" reads, reused directly for the split-review layout below.
    @State private var reviewPdfDocument: PDFDocument?
    /// The exact original bytes `handleAiPdfPicked` read from disk, kept
    /// alongside `reviewPdfDocument` and saved by `commit()` instead of
    /// re-deriving bytes from the `PDFDocument` via `dataRepresentation()`.
    /// Real-device root cause (owner report, 2026-12-03): `commit()` used
    /// to call `reviewPdfDocument?.dataRepresentation()`, which PDFKit can
    /// -- and, for real bank-issued statement PDFs with owner-password
    /// permission restrictions, does -- return `nil` for, silently
    /// skipping `saveStatementImage` with no error surfaced anywhere.
    /// `handleAiPdfPicked` already has the real file bytes before it ever
    /// constructs a `PDFDocument`; keeping and reusing them here instead
    /// removes the failure-prone re-serialization step entirely.
    @State private var reviewPdfData: Data?
    /// Real status for whatever step is actually running right now --
    /// never a single static "working" string. A real multi-page
    /// statement's extraction can take several minutes; see
    /// `handleAiPdfPicked` for the actual steps this reflects.
    @State private var aiStatusText = ""
    @State private var aiUnavailableReason: StatementExtractorUnavailableReason?
    @State private var aiError: String?

    var body: some View {
        NavigationStack {
            Group {
                if let parsed, importSourceHasPdfToReview(parsed.source), let reviewPdfDocument {
                    splitReviewLayout(result: parsed, document: reviewPdfDocument)
                } else {
                    Form {
                        if let parsed {
                            previewSections(for: parsed)
                        } else {
                            pickerSection
                        }
                    }
                }
            }
            .navigationTitle("Import statement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if let parsed {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import") { commit(parsed) }
                            .buttonStyle(.glassProminent)
                            .disabled(isCommitting || !canCommit(parsed))
                    }
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: importableContentTypes,
                allowsMultipleSelection: false
            ) { result in
                handlePicked(result)
            }
            .fileImporter(
                isPresented: $showAiPdfPicker,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: false
            ) { result in
                handleAiPdfPicked(result)
            }
            .sheet(isPresented: $linkingBankAccount) {
                LinkBankAccountView(session: session, manager: bankLinkManager)
            }
            .alert(
                "Local AI processing isn't available",
                isPresented: Binding(
                    get: { aiUnavailableReason != nil },
                    set: { isPresented in if !isPresented { aiUnavailableReason = nil } }
                )
            ) {
                Button("Use \u{201c}View statement (PDF)\u{2026}\u{201d} instead") {
                    aiUnavailableReason = nil
                    dismiss()
                }
                Button("OK", role: .cancel) { aiUnavailableReason = nil }
            } message: {
                Text(aiUnavailableMessage(for: aiUnavailableReason))
            }
        }
    }

    private var importableContentTypes: [UTType] {
        [
            .commaSeparatedText,
            .plainText,
            UTType(filenameExtension: "qif") ?? .plainText,
            UTType(filenameExtension: "ofx") ?? .plainText,
            UTType(filenameExtension: "qfx") ?? .plainText,
            .data,
        ]
    }

    @ViewBuilder
    private var pickerSection: some View {
        if linkedBankLinks.isEmpty {
            Section {
                Button("Connect a bank account\u{2026}") { linkingBankAccount = true }
                    .accessibilityIdentifier("importStatement.connectBank")
            } footer: {
                Text(
                    "Link \(account.name) to your bank through SimpleFIN, so future statements sync here instead of a file you pick by hand."
                )
            }
        } else {
            Section("Linked bank accounts") {
                ForEach(linkedBankLinks) { link in
                    syncNowRow(for: link)
                }
            }
        }
        Section {
            Button("Choose statement file\u{2026}") { showFilePicker = true }
                .accessibilityIdentifier("importStatement.choose")
        } footer: {
            Text("QIF, OFX/QFX, or CSV. For a PDF statement, use \u{201c}View statement (PDF)\u{2026}\u{201d} on the Reconcile screen instead.")
        }
        if let parseError {
            Section {
                Text(parseError).foregroundStyle(.red)
            }
        }
        // Three explicit closures, not a `Section("title") { } footer: { }`
        // shorthand -- that combination doesn't type-infer (confirmed by
        // the real Xcode compile, not `swift test` on Linux, in
        // ReconcileView's own add-transaction form); this fully explicit
        // form is unambiguous.
        Section {
            Toggle("No transactions on first page", isOn: $noTransactionsOnFirstPage)
                .accessibilityIdentifier("importStatement.localAi.noFirstPageTransactions")
            Toggle("No transactions on last page", isOn: $noTransactionsOnLastPage)
                .accessibilityIdentifier("importStatement.localAi.noLastPageTransactions")
            Button("Process Statement with Local AI\u{2026}") { startLocalAiExtraction() }
                .accessibilityIdentifier("importStatement.localAi.start")
                .disabled(isExtractingWithAi)
            if isExtractingWithAi {
                HStack {
                    ProgressView()
                    Text(aiStatusText)
                        .foregroundStyle(.secondary)
                }
            }
            if let aiError {
                Text(aiError).foregroundStyle(.red).font(.footnote)
            }
        } header: {
            Text("Process with local AI")
        } footer: {
            Text(
                "Experimental: uses Apple Intelligence's on-device model to read a PDF statement. You'll review every extracted row before anything is posted -- nothing is committed automatically. A cover or summary page usually only shows balance figures, not real transactions -- leave its checkbox on so those balances are never misread as transaction rows."
            )
        }
    }

    /// Every `BankLink` whose target is this screen's own account -- a
    /// SimpleFIN connection links one SimpleFIN account to one Saldima
    /// account, so there's normally at most one, but nothing stops a user
    /// (today, through `BankLinksView`) from linking the same target twice.
    private var linkedBankLinks: [BankLink] {
        bankLinkManager.links.filter { $0.targetAccountGuid == account.guid }
    }

    private func syncNowRow(for link: BankLink) -> some View {
        let syncing = syncingLinkId == link.id
        return Button {
            syncNow(link)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.label)
                    Text(link.lastSyncedAt.map { "Last synced \($0)" } ?? "Never synced")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if syncing {
                    ProgressView()
                } else {
                    Text("Sync now")
                }
            }
        }
        .disabled(syncingLinkId != nil)
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityIdentifier("importStatement.syncNow.\(link.id)")
    }

    @ViewBuilder
    private func previewSections(for result: ImportResult) -> some View {
        Section {
            LabeledContent("File", value: fileName)
            LabeledContent("Format", value: result.source.rawValue.uppercased())
            LabeledContent("Rows found", value: "\(result.rows.count)")
        }
        if !result.warnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        Section {
            DatePicker("Statement date", selection: $reviewStatementDate, displayedComponents: .date)
                .accessibilityIdentifier("importStatement.statementDate")
            HStack {
                Text("Beginning balance")
                Spacer()
                TextField("0.00", text: $reviewBeginningBalanceText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityIdentifier("importStatement.beginningBalance")
            HStack {
                Text("Ending balance")
                Spacer()
                TextField("0.00", text: $reviewEndingBalanceText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityIdentifier("importStatement.endingBalance")
        } header: {
            Text("Statement")
        } footer: {
            Text(
                "Pre-filled from on-device extraction when available, but always editable -- review and correct these before importing. Saved as this account's statement record on \u{201c}Import\u{201d}, so a later reconciliation pass can use it."
            )
        }
        Section {
            Picker("Default account", selection: $defaultAccountGuid) {
                Text("Choose an account").tag(Guid?.none)
                ForEach(session.accountOptions(), id: \.guid) { option in
                    Text(String(repeating: "  ", count: option.depth) + option.name)
                        .tag(Guid?.some(option.guid))
                }
            }
            .accessibilityIdentifier("importStatement.defaultAccount")
        } footer: {
            // Deliberately names `account.name` here -- not to default
            // to it (see the `defaultAccountGuid` doc comment above),
            // but because the real, investigated root cause of "why do
            // I have to pick the account again" was this field being
            // mistaken for `account` itself: it's a genuinely different
            // account (the uncategorized/unmatched rows' other side),
            // and `account` -- the one actually being reconciled -- is
            // never re-asked anywhere on this screen (it's fixed as
            // `targetAccountGuid` in `commit()` below). Naming both
            // explicitly here is meant to make that distinction obvious
            // in the moment, rather than leaving "Default account" to
            // read as a vague re-ask of the same thing.
            Text(
                "Not \(account.name) -- that's already fixed as the account you're reconciling. This is the account used for any row whose category isn't mapped below, and to balance any CSV split row whose categories don't already add up to the row's total."
            )
        }
        let categoryKeys = categories(in: result)
        if !categoryKeys.isEmpty {
            Section("Categories") {
                ForEach(categoryKeys, id: \.self) { category in
                    Picker(selection: categoryBinding(category)) {
                        Text("Use default account").tag(Guid?.none)
                        ForEach(session.accountOptions(), id: \.guid) { option in
                            Text(String(repeating: "  ", count: option.depth) + option.name)
                                .tag(Guid?.some(option.guid))
                        }
                    } label: {
                        Text(category)
                    }
                }
            }
        }
        Section("Transactions") {
            ForEach(Array(result.rows.enumerated()), id: \.offset) { index, row in
                rowView(index: index, row: row)
            }
        }
        if let commitError {
            Section {
                Text(commitError).foregroundStyle(.red)
            }
        }
    }

    /// The real feedback this exists for: reviewing extracted rows with
    /// nothing to check them against, the owner found whole sentences
    /// about fees misidentified as transaction rows. Splits the screen in
    /// half -- the usual review `Form` on top, the actual source PDF
    /// (`PDFStatementPageView`, the same wrapper `ReconcileView`'s own
    /// "View statement (PDF)…" already uses, reused directly rather than
    /// building a second one) on the bottom -- so the owner can scroll
    /// the statement alongside the row list and exclude anything that
    /// isn't really a transaction. No per-row page/position info exists
    /// to jump to or highlight (`ExtractedStatementTransaction` carries
    /// only date/description/amount/notes -- nothing from the PDF
    /// extraction step records where on the page a row came from), so
    /// this is deliberately just a plain, scrollable PDF pane alongside
    /// the list, not per-row highlighting.
    private func splitReviewLayout(result: ImportResult, document: PDFDocument) -> some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Form {
                    previewSections(for: result)
                }
                .frame(height: proxy.size.height / 2)
                Divider()
                PDFStatementPageView(document: document)
                    .frame(height: proxy.size.height / 2)
                    .overlay {
                        RoundedRectangle(cornerRadius: ConcentricRadius.card, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                    }
                    .padding(.horizontal, Spacing.xs)
                    .padding(.top, Spacing.xs)
            }
        }
    }

    private func rowView(index: Int, row: ImportRow) -> some View {
        let included = !excludedIndices.contains(index)
        let duplicate = isLikelyDuplicate(row, existing: existingEntries)
        return Button {
            if included {
                excludedIndices.insert(index)
            } else {
                excludedIndices.remove(index)
            }
        } label: {
            HStack {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(included ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(rowTitle(row))
                    HStack(spacing: 6) {
                        Text(row.date)
                        if !row.category.isEmpty {
                            Text("\u{2022} \(row.category)")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if duplicate {
                        Text("Possible duplicate")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
                Text(session.formatted(row.amount))
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityIdentifier("importStatement.row.\(index)")
    }

    private func rowTitle(_ row: ImportRow) -> String {
        if !row.payee.isEmpty { return row.payee }
        if !row.memo.isEmpty { return row.memo }
        return "(no description)"
    }

    /// Existing posted splits on the target account, for `isLikelyDuplicate`.
    private var existingEntries: [ExistingEntry] {
        session.transactions.flatMap { transaction in
            transaction.splits
                .filter { $0.accountGuid == account.guid }
                .map { ExistingEntry(date: String(transaction.date.prefix(10)), amount: $0.value) }
        }
    }

    /// Every distinct `categoryKey` across both row-level and CSV-split
    /// categories, in the same normalised form `planImport` maps through.
    private func categories(in result: ImportResult) -> [String] {
        var seen: Set<String> = []
        var keys: [String] = []
        for row in result.rows {
            for raw in [row.category] + row.splits.map(\.category) {
                let key = categoryKey(raw)
                guard !key.isEmpty, !seen.contains(key) else { continue }
                seen.insert(key)
                keys.append(key)
            }
        }
        return keys.sorted()
    }

    private func categoryBinding(_ category: String) -> Binding<Guid?> {
        Binding(
            get: { categoryAccountGuids[category] },
            set: { newValue in
                if let newValue {
                    categoryAccountGuids[category] = newValue
                } else {
                    categoryAccountGuids.removeValue(forKey: category)
                }
            }
        )
    }

    private func canCommit(_ result: ImportResult) -> Bool {
        guard defaultAccountGuid != nil else { return false }
        return result.rows.indices.contains { !excludedIndices.contains($0) }
    }

    private func handlePicked(_ result: Result<[URL], Error>) {
        parseError = nil
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        do {
            let data = try Data(contentsOf: url)
            // Checked by actual magic bytes, never by `url.pathExtension`:
            // a real statement once arrived with an extension (or none)
            // that didn't say "pdf", fell through to here, and choked the
            // text importer on raw PDF bytes with a confusing "No date
            // column found" error. This file type no longer has an import
            // path of its own at all (see ReconcileView's "View statement
            // (PDF)…"), so route there plainly instead of trying to parse it.
            guard !isPdfData(data) else {
                parseError =
                    "This looks like a PDF statement -- use \u{201c}View statement (PDF)\u{2026}\u{201d} on the Reconcile screen instead."
                return
            }
            let imported = try parseImportFile(fileName: name, text: decodeText(data))
            applyParsed(imported, fileName: name)
        } catch let error as ImportFormatError {
            parseError = error.message
        } catch {
            parseError = "Couldn't read that file: \(error.localizedDescription)"
        }
    }

    /// Fetches one linked bank account's SimpleFIN transactions and lands
    /// on the same preview/commit screen a file import would, via the same
    /// state this view already sets in `handlePicked`. Only ever runs from
    /// this button tap -- never automatic or backgrounded.
    private func syncNow(_ link: BankLink) {
        parseError = nil
        syncingLinkId = link.id
        Task {
            let result = await bankLinkManager.syncNow(link)
            syncingLinkId = nil
            guard let result else {
                parseError = bankLinkManager.lastError ?? "Couldn't sync this bank account."
                return
            }
            applyParsed(result, fileName: link.label)
        }
    }

    /// `pdfDocument` is only ever non-`nil` from `handleAiPdfPicked`, for
    /// the one source (`.localAI`) `importSourceHasPdfToReview` actually
    /// covers today -- every other caller passes `nil`, so the split
    /// review layout only ever appears for an extraction that really has
    /// a source PDF behind it.
    private func applyParsed(
        _ imported: ImportResult,
        fileName name: String,
        pdfDocument: PDFDocument? = nil,
        pdfData: Data? = nil
    ) {
        fileName = name
        // Pre-filled to the account being reconciled, per the owner's own
        // explicit override -- see this property's own doc comment above
        // for the wash-transaction tradeoff this reverses. Still a plain
        // `Picker` binding, so it stays fully editable.
        defaultAccountGuid = account.guid
        categoryAccountGuids = [:]
        // Reset to defaults on every new parse; `reportExtractedStatementInfo`
        // (the Local AI path's own extraction callback) overwrites these
        // right after, when it has something real to report.
        reviewStatementDate = Date()
        reviewBeginningBalanceText = ""
        reviewEndingBalanceText = ""
        let existing = existingEntries
        if imported.source == .liveSync {
            // Id-based dedup first (`saldima/simplefin-id`, an exact match
            // on the SimpleFIN transaction's own id -- a definite
            // duplicate), falling back to the fuzzy amount+date heuristic
            // below for a row with no id, or whose id was never tagged on
            // any existing transaction (a SimpleFIN sync from before this
            // slot existed, or a duplicate of a manually entered/QIF/CSV
            // row that never carries one at all).
            let existingSimplefinIds = Set(session.transactions.compactMap(\.simplefinId))
            excludedIndices = Set(
                imported.rows.indices.filter {
                    isLikelyDuplicateSimplefinRow(
                        imported.rows[$0],
                        existingSimplefinIds: existingSimplefinIds,
                        existing: existing
                    )
                }
            )
        } else {
            excludedIndices = Set(
                imported.rows.indices.filter { isLikelyDuplicate(imported.rows[$0], existing: existing) }
            )
        }
        reviewPdfDocument = pdfDocument
        reviewPdfData = pdfData
        parsed = imported
    }

    /// Checks availability synchronously, every time -- never cached --
    /// before ever showing the PDF picker: no point asking the user to
    /// pick a file for a model that can't run right now.
    private func startLocalAiExtraction() {
        aiError = nil
        switch statementExtractor.availability() {
        case .available:
            showAiPdfPicker = true
        case .unavailable(let reason):
            aiUnavailableReason = reason
        }
    }

    /// Reuses `StatementExtractorUnavailableReason.userMessage`
    /// (`SaldimaCore`) -- the same canonical wording
    /// `StatementExtractorError.errorDescription` falls back on if
    /// `extractStatement` ever throws `.notAvailable` mid-extraction,
    /// so the two surfaces can't drift apart.
    private func aiUnavailableMessage(for reason: StatementExtractorUnavailableReason?) -> String {
        reason?.userMessage ?? ""
    }

    /// Checked by actual magic bytes (`isPdfData`), never by
    /// `url.pathExtension` -- the same real-world lesson as
    /// `handlePicked`'s own guard and `ReconcileView`'s PDF picker.
    /// PDFKit's own page-by-page `PDFPage.string` text extraction (the
    /// only thing the old, now-removed `PDFStatementReader.swift` ever
    /// did) is reused here too, but the text goes to
    /// `statementExtractor` instead of a regex heuristic.
    private func handleAiPdfPicked(_ result: Result<[URL], Error>) {
        aiError = nil
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            aiError = "Couldn't read that file."
            return
        }
        guard isPdfData(data), let document = PDFDocument(data: data) else {
            aiError = "That file doesn't look like a PDF."
            return
        }
        // Set *before* the PDF's own text extraction below -- which is
        // real, synchronous `PDFKit` work that can itself take a
        // noticeable moment on a long statement -- so the spinner and a
        // real step label appear immediately on tap, rather than only
        // once the on-device model call starts.
        isExtractingWithAi = true
        aiStatusText = "Extracting text from PDF\u{2026}"
        // Both checkboxes are checked by default (`noTransactionsOnFirstPage`/
        // `noTransactionsOnLastPage`'s own doc comment): indices into
        // `pageTexts` below, matching `StatementExtractor.extractStatement`'s
        // own `metadataOnlyPages` contract. A single-page statement with
        // both boxes checked flags index 0 only -- the `Set` collapses the
        // duplicate on its own.
        let pageTexts = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
        var metadataOnlyPages: Set<Int> = []
        if !pageTexts.isEmpty {
            if noTransactionsOnFirstPage { metadataOnlyPages.insert(0) }
            if noTransactionsOnLastPage { metadataOnlyPages.insert(pageTexts.count - 1) }
        }
        Task {
            aiStatusText = "Analyzing statement with on-device AI (this can take a few minutes)\u{2026}"
            do {
                var extracted: ExtractedStatement?
                for try await update in statementExtractor.extractStatement(
                    fromPageTexts: pageTexts, metadataOnlyPages: metadataOnlyPages
                ) {
                    switch update {
                    case .progress(let progress):
                        aiStatusText = Self.statusText(for: progress)
                    case .finished(let result):
                        extracted = result
                    }
                }
                guard let extracted else {
                    throw StatementExtractorError.extractionFailed("no result was produced")
                }
                aiStatusText = "Finishing up\u{2026}"
                let statementText = pageTexts.joined(separator: "\n")
                let fallbackYear = Calendar.current.component(.year, from: Date())
                // `applyParsed` runs first -- it resets the review fields
                // to their plain defaults on every new parse -- so
                // `reportExtractedStatementInfo` right after is what gets
                // to actually win with whatever this extraction really found.
                applyParsed(
                    mapExtractedStatementTransactions(
                        extracted.transactions,
                        statementText: statementText,
                        fallbackYear: fallbackYear,
                        pageWarnings: extracted.warnings
                    ),
                    fileName: "Local AI extraction",
                    pdfDocument: document,
                    pdfData: data
                )
                reportExtractedStatementInfo(extracted, statementText: statementText, fallbackYear: fallbackYear)
                isExtractingWithAi = false
            } catch {
                isExtractingWithAi = false
                aiError = "Couldn't process that statement: \(error.localizedDescription)"
            }
        }
    }

    /// Real, concrete wording for each step `OnDeviceStatementExtractor`'s
    /// per-page loop actually completes -- never a fake evenly-spaced
    /// progress bar. Investigated `LanguageModelSession.streamResponse(generating:)`
    /// (token-by-token partial-`Generable`-snapshot streaming) as a
    /// still-more-granular alternative; this per-page-completion signal
    /// was kept instead because it needs no additional, unverifiable
    /// FoundationModels API surface beyond the `session.respond(generating:)`
    /// call already proven in this exact file, while still reflecting a
    /// real step completing rather than a guess.
    private static func statusText(for progress: StatementExtractionProgress) -> String {
        switch progress {
        case .pageCompleted(let pageNumber, let totalPages, let transactionsSoFar):
            let transactionWord = transactionsSoFar == 1 ? "transaction" : "transactions"
            return "Analyzing statement with on-device AI (this can take a few minutes)\u{2026} "
                + "page \(pageNumber) of \(totalPages), \(transactionsSoFar) \(transactionWord) found so far"
        }
    }

    /// Populates this screen's own `reviewStatementDate`/
    /// `reviewBeginningBalanceText`/`reviewEndingBalanceText` review
    /// fields with whatever statement date/beginning balance/ending
    /// balance the extraction found -- resolving the date the exact same
    /// way a transaction row's own date is resolved (including the
    /// year-inference fallback for a bare "09/05"-style date with no
    /// year) -- and, independently, still hands the date/ending balance
    /// up to `onStatementInfoExtracted`, so `ReconcileView`'s own
    /// "Statement date"/"Statement ending balance" fields for its later
    /// Finish-Reconciling flow keep working exactly as before. Each
    /// review field is only overwritten when this extraction actually
    /// found something for it (an empty/missing value leaves whatever
    /// `applyParsed` already reset it to, never blanking out a value the
    /// owner might have started correcting).
    private func reportExtractedStatementInfo(_ extracted: ExtractedStatement, statementText: String, fallbackYear: Int) {
        var date: Date?
        if let statementDate = extracted.statementDate,
           let iso = parseImportDate(statementDate, inferringYearFrom: statementText, fallbackYear: fallbackYear) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            date = formatter.date(from: iso)
        }
        if let date {
            reviewStatementDate = date
        }
        let beginningBalance = extracted.beginningBalance?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let beginningBalance, !beginningBalance.isEmpty {
            reviewBeginningBalanceText = beginningBalance
        }
        let endingBalance = extracted.endingBalance?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let endingBalance, !endingBalance.isEmpty {
            reviewEndingBalanceText = endingBalance
        }
        guard date != nil || !(endingBalance ?? "").isEmpty else { return }
        onStatementInfoExtracted?(date, (endingBalance?.isEmpty ?? true) ? nil : endingBalance)
    }

    private func decodeText(_ data: Data) -> String {
        String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
    }

    private func commit(_ result: ImportResult) {
        guard let defaultAccountGuid else { return }
        let includedRows = result.rows.indices
            .filter { !excludedIndices.contains($0) }
            .map { result.rows[$0] }
        let mapping = ImportMapping(
            targetAccountGuid: account.guid,
            defaultAccountGuid: defaultAccountGuid,
            categoryAccounts: categoryAccountGuids
        )
        do {
            // `planImport` maps `includedRows` to `planned` one-for-one, in
            // order -- zipping them back together is how each posted
            // transaction's SimpleFIN id (`row.reference`, set only for a
            // `.liveSync` row by `mapSimplefinTransactions`) gets tagged,
            // without teaching `PlannedTransaction` (a straight port of the
            // web track's own type) anything mobile-only.
            let planned = try planImport(includedRows, mapping: mapping)
            commitError = nil
            isCommitting = true
            let source = result.source

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            let periodEnd = formatter.string(from: reviewStatementDate)
            // No dedicated "period start" review field exists (the owner's
            // own instruction only asked for three fields: beginning
            // balance, ending balance, statement date) -- the earliest
            // included row's own date is the most defensible stand-in,
            // clamped so it can never land after `periodEnd` (which
            // `BookStore.createStatement` would otherwise reject).
            let periodStart = (includedRows.map(\.date) + [periodEnd]).min() ?? periodEnd
            let beginningBalanceText = reviewBeginningBalanceText.trimmingCharacters(in: .whitespacesAndNewlines)
            let endingBalanceText = reviewEndingBalanceText.trimmingCharacters(in: .whitespacesAndNewlines)
            let beginningBalance =
                (try? Money.parse(beginningBalanceText.isEmpty ? "0" : beginningBalanceText, fraction: session.fraction)) ?? .zero
            let endingBalance =
                (try? Money.parse(endingBalanceText.isEmpty ? "0" : endingBalanceText, fraction: session.fraction)) ?? .zero
            // Only the Local AI PDF-review path ever has a source PDF to
            // keep (`reviewPdfData`, set only by `applyParsed`'s own
            // `pdfData:` parameter) -- `nil` for every other import
            // source, same as `reviewPdfData` itself. Read before the
            // `Task` below so this captures today's bytes, not whatever
            // `reviewPdfData` happens to hold by the time that task
            // actually runs. Deliberately the original file bytes
            // (`reviewPdfData`), never `reviewPdfDocument?.dataRepresentation()`
            // -- see `reviewPdfData`'s own doc comment for the real-device
            // bug that re-serialization caused.
            let statementPdfData = reviewPdfData

            Task {
                for (row, transaction) in zip(includedRows, planned) {
                    await session.post(
                        dateString: transaction.date,
                        description: transaction.description,
                        splits: transaction.splits.map { ($0.accountGuid, $0.value) },
                        simplefinId: source == .liveSync && !row.reference.isEmpty ? row.reference : nil
                    )
                }
                // `commit()` is the one place every import source already
                // converges, so this is the one place a `Statement`
                // record is created too -- tagged with this account and
                // whatever beginning/ending balance/date the owner
                // reviewed above (extracted or hand-entered either way).
                // Never blocks the import: a failure here only sets
                // `session.lastError`, the same "best effort, never
                // undoes what already posted" posture `post` itself uses.
                let statementGuid = await session.createStatement(
                    accountGuid: account.guid,
                    periodStart: periodStart,
                    periodEnd: periodEnd,
                    beginningBalance: beginningBalance,
                    endingBalance: endingBalance,
                    source: Self.statementSourceTag(for: source)
                )
                // The Audits feature's own persistence: previously this
                // reviewed PDF was discarded the moment this sheet
                // dismissed (held only in `@State`), so nothing survived
                // for later audit/export. Attached to the real
                // `Statement` just created above, not a guessed
                // association -- `nil` either when there's no PDF to
                // keep (every non-Local-AI import source) or if creating
                // the statement record itself failed.
                if let statementGuid, let statementPdfData {
                    session.saveStatementImage(statementPdfData, statementGuid: statementGuid)
                }
                isCommitting = false
                dismiss()
            }
        } catch {
            commitError = "Couldn't plan these transactions: \(error.localizedDescription)"
        }
    }

    /// Free-text tag for the `Statement` record's own `source` field,
    /// mirroring the web engine's own example values (`"local-ai-import"`,
    /// `"ofx-import"`) for every `ImportSource` this screen can commit.
    private static func statementSourceTag(for source: ImportSource) -> String {
        switch source {
        case .qif: return "qif-import"
        case .csv: return "csv-import"
        case .ofx: return "ofx-import"
        case .liveSync: return "simplefin-import"
        case .localAI: return "local-ai-import"
        }
    }
}

#Preview {
    ImportStatementView(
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
