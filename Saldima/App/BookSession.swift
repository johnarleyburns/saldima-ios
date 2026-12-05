// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaCore

/// Owns the standalone books on this device. Like GnuCash desktop, there is no
/// single "root" book: each `.gnucash` file is a company, and the file in
/// Documents is the source of truth. No network call is ever made.
@MainActor
@Observable
final class BookSession {
    private(set) var store: BookStore?
    private(set) var bookURL: URL?
    private(set) var books: [URL] = []
    private(set) var accounts: [Account] = []
    private(set) var transactions: [StoredTransaction] = []
    private(set) var balances: [Guid: Money] = [:]
    /// Every figure here is already display-signed (GnuCash's default
    /// reverse-balance convention): a liability/credit/payable/income/
    /// equity balance reads positive, matching `AccountRollup
    /// .displayTotals`/`netWorth`.
    private(set) var totals: [Guid: Money] = [:]
    private(set) var assets: Money = .zero
    private(set) var liabilities: Money = .zero
    private(set) var netAssets: Money = .zero
    private(set) var profit: Money = .zero
    private(set) var fraction: Int64 = 100
    private(set) var currencyCode: String = "USD"
    private(set) var isLoading = false
    private(set) var customers: [Customer] = []
    private(set) var invoices: [Invoice] = []
    private(set) var vendors: [Vendor] = []
    private(set) var bills: [Bill] = []
    private(set) var scheduledTransactions: [ScheduledTransaction] = []
    /// Due (or soon-due) instances as of the last refresh -- "check on
    /// open": recomputed, and any auto-create schedules posted, every time
    /// `refresh()` runs (on open and after every mutation). No background
    /// job exists.
    private(set) var dueScheduledInstances: [DueScheduledInstance] = []
    private(set) var budgets: [Budget] = []
    private(set) var prices: [Price] = []
    /// Every statement record in the book (`SaldimaCore.Statement`) --
    /// read for the Audits screen, which cross-references a persisted
    /// statement image's filename-encoded guid against this list to
    /// show its real account/period/balance.
    private(set) var statements: [Statement] = []
    var lastError: String?

    private let ids: any IDGenerator

    init(ids: any IDGenerator = SystemIDGenerator()) {
        self.ids = ids
    }

    var isOpen: Bool { store != nil }
    var bookName: String { bookURL?.lastPathComponent ?? "No book" }

    func refreshLibrary() {
        do {
            let directory = try Self.documentsDirectory()
            books = try FileManager.default
                .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "gnucash" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            lastError = Self.message(for: error)
        }
    }

    /// Opens the first book, or creates a personal one on first run.
    func openDefaultBook() async {
        refreshLibrary()
        guard store == nil else { return }
        do {
            if let first = books.first {
                try await open(url: first)
                return
            }
            let url = try Self.documentsDirectory().appendingPathComponent("Saldima.gnucash")
            try BookWriter.create(at: url, template: BookTemplates.personal, ids: ids)
            try await open(url: url)
        } catch {
            lastError = Self.message(for: error)
        }
    }

    func open(url: URL) async throws {
        isLoading = true
        defer { isLoading = false }
        await store?.close()
        let opened = try BookStore(url: url)
        store = opened
        bookURL = url
        refreshLibrary()
        try await refresh()
    }

    /// Creates a company file from a template. Names are unique on disk.
    func createBook(named name: String, template: BookTemplate, currency: BookCurrency) async {
        do {
            let directory = try Self.documentsDirectory()
            let base = Self.fileName(from: name)
            var url = directory.appendingPathComponent("\(base).gnucash")
            var number = 1
            while FileManager.default.fileExists(atPath: url.path) {
                number += 1
                url = directory.appendingPathComponent("\(base) \(number).gnucash")
            }
            try BookWriter.create(at: url, template: template, currency: currency, ids: ids)
            try await open(url: url)
        } catch {
            lastError = Self.message(for: error)
        }
    }

    /// Imports an existing `.gnucash` (XML or SQLite) into this device's
    /// library. XML is the canonical format, so an XML source is copied in
    /// as-is; a desktop SQLite-dialect source is read through
    /// `SQLiteBookReader` and materialized as XML, so either way it opens
    /// and edits exactly like a book created on-device.
    func importBook(from source: URL) async {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            let directory = try Self.documentsDirectory()
            var destination = directory.appendingPathComponent(source.lastPathComponent)
            var number = 1
            while FileManager.default.fileExists(atPath: destination.path) {
                number += 1
                let stem = source.deletingPathExtension().lastPathComponent
                destination = directory.appendingPathComponent("\(stem) \(number).gnucash")
            }
            switch try BookFile.detect(at: source) {
            case .xml:
                // Already the canonical format: just copy it in.
                // `copyItem` does not reliably carry over a requested
                // protection class from the source, so set it explicitly
                // on the copy rather than relying on inheritance.
                try FileManager.default.copyItem(at: source, to: destination)
                SaldimaFileProtection.protect(destination)
            case .sqlite:
                // Desktop SQLite dialect is an import boundary only.
                let snapshot = try SQLiteBookReader.read(at: source)
                try BookImporter.materialize(snapshot, at: destination, ids: ids)
            }
            try await open(url: destination)
        } catch {
            lastError = Self.message(for: error)
        }
    }

    /// Builds a gzip GnuCash XML export of the open book for the share sheet.
    /// The live working file already is gzip GnuCash XML, so exporting is
    /// just sharing its current bytes -- lossless, unlike rebuilding a
    /// narrow `BookSnapshot` and re-serializing from scratch.
    func exportXML() async -> (data: Data, filename: String)? {
        guard let bookURL else { return nil }
        do {
            let data = try Data(contentsOf: bookURL)
            let stem = bookURL.deletingPathExtension().lastPathComponent
            return (data, "\(stem)-xml.gnucash")
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    /// One account's register as a QIF file, the same format
    /// `packages/importers` reads and writes on the web track.
    func exportQif(accountGuid: Guid) -> (data: Data, filename: String)? {
        exportRegister(accountGuid: accountGuid, extension: "qif", serialize: serializeQif)
    }

    /// One account's register as a CSV file, the same format
    /// `packages/importers` reads and writes on the web track.
    func exportCsv(accountGuid: Guid) -> (data: Data, filename: String)? {
        exportRegister(accountGuid: accountGuid, extension: "csv", serialize: serializeCsv)
    }

    private func exportRegister(
        accountGuid: Guid,
        extension fileExtension: String,
        serialize: ([RegisterExportRow]) throws -> String
    ) -> (data: Data, filename: String)? {
        guard let account = accounts.first(where: { $0.guid == accountGuid }) else { return nil }
        let names = Dictionary(uniqueKeysWithValues: accounts.map { ($0.guid, $0.name) })
        let rows = registerExportRows(transactions: transactions, accountNames: names, accountGuid: accountGuid)
        do {
            let text = try serialize(rows)
            let filename = registerExportFilename(accountName: account.name, extension: fileExtension)
            return (Data(text.utf8), filename)
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    @discardableResult
    func save(_ draft: AccountDraft, editing account: Account?) async -> Bool {
        guard let store else { return false }
        do {
            if let account {
                try await store.updateAccount(account.guid, with: draft)
            } else {
                try await store.createAccount(draft, ids: ids)
            }
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Creates a brand-new account and hands back its guid -- unlike
    /// `save`, which only reports success/failure. Added for the
    /// Receipts "New expense account…" flow (`ReceiptsView.swift`),
    /// which needs to select the account it just created immediately,
    /// without re-deriving its guid by re-scanning `accounts` for a
    /// name match.
    @discardableResult
    func createAccount(_ draft: AccountDraft) async -> Guid? {
        guard let store else { return nil }
        do {
            let guid = try await store.createAccount(draft, ids: ids)
            try await refresh()
            return guid
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    @discardableResult
    func delete(_ account: Account) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteAccount(account.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    func formatted(_ value: Money) -> String {
        (try? value.displayFormatted(fraction: fraction, currencyCode: currencyCode)) ?? "—"
    }

    /// Posts a transaction with two or more splits, each a signed amount
    /// (debit positive, credit negative); the splits used must sum to zero.
    /// Two legs cover a simple payment; more support entries with a tax or
    /// fee line (expense + input tax + payable, say).
    @discardableResult
    func post(
        date: Date,
        description: String,
        splits: [(account: Guid, amount: Money)]
    ) async -> Bool {
        guard let store else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        do {
            try await store.post(
                date: formatter.string(from: date),
                description: description,
                splits: splits.map { StoredSplit(accountGuid: $0.account, value: $0.amount) },
                ids: ids
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Same as `post(date:description:splits:)`, but takes the `yyyy-MM-dd`
    /// date string directly instead of a `Date` -- for callers (the
    /// statement importer's `planImport` output) that already have an
    /// ISO date string and shouldn't round-trip it through `Date` just to
    /// come straight back out through the same formatter.
    @discardableResult
    func post(
        dateString: String,
        description: String,
        splits: [(account: Guid, amount: Money)],
        simplefinId: String? = nil
    ) async -> Bool {
        guard let store else { return false }
        do {
            try await store.post(
                date: dateString,
                description: description,
                splits: splits.map { StoredSplit(accountGuid: $0.account, value: $0.amount) },
                simplefinId: simplefinId,
                ids: ids
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// The same action as checking a row off in GnuCash's Reconcile window.
    @discardableResult
    func setSplitReconcileState(
        transactionGuid: Guid,
        splitGuid: Guid,
        state: String,
        reconcileDate: Date?
    ) async -> Bool {
        guard let store else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        do {
            try await store.setSplitReconcileState(
                transactionGuid: transactionGuid,
                splitGuid: splitGuid,
                state: state,
                reconcileDate: reconcileDate.map { "\(formatter.string(from: $0)) 00:00:00 +0000" }
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Voids a transaction (GnuCash's "Void Transaction", not a delete): the
    /// original splits are preserved for audit but zeroed, so the
    /// transaction stops affecting any balance.
    @discardableResult
    func voidTransaction(_ guid: Guid, reason: String) async -> Bool {
        guard let store else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let voidTime = "\(formatter.string(from: Date())) 00:00:00 +0000"
        do {
            try await store.voidTransaction(guid, reason: reason, voidTime: voidTime)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Reverses `voidTransaction`.
    @discardableResult
    func unvoidTransaction(_ guid: Guid) async -> Bool {
        guard let store else { return false }
        do {
            try await store.unvoidTransaction(guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Actually deletes a posted transaction outright -- distinct from
    /// `voidTransaction`, which keeps it for audit with its splits
    /// zeroed. Used by Reconcile's "Select and delete…": the owner's own
    /// explicit confirmation is that "Reset" must stay exactly as-is
    /// (it only ever clears reconcile-session progress), so this is the
    /// one path that actually removes the underlying transaction.
    @discardableResult
    func deleteTransaction(_ guid: Guid) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteTransaction(guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Scheduled transactions

    @discardableResult
    func saveScheduledTransaction(_ draft: ScheduledTransactionDraft) async -> Bool {
        guard let store else { return false }
        do {
            try await store.createScheduledTransaction(draft, ids: ids)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func updateScheduledTransaction(_ guid: Guid, with draft: ScheduledTransactionEditDraft) async -> Bool {
        guard let store else { return false }
        do {
            try await store.updateScheduledTransaction(guid, with: draft)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func delete(_ scheduled: ScheduledTransaction) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteScheduledTransaction(scheduled.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Posts a real transaction from the schedule's template splits and
    /// advances it past the instance's own date -- not "today".
    @discardableResult
    func approve(_ instance: DueScheduledInstance) async -> Bool {
        guard let store else { return false }
        do {
            try await store.approveScheduledInstance(instance.scheduledTransactionGuid, date: instance.date, ids: ids)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Advances the schedule past this instance's date without posting
    /// anything -- **permanently**: there is no deferred/postponed list.
    @discardableResult
    func skip(_ instance: DueScheduledInstance) async -> Bool {
        guard let store else { return false }
        do {
            try await store.skipScheduledInstance(instance.scheduledTransactionGuid, date: instance.date)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Budgets

    /// Accounts a budget grid shows: visible, non-placeholder, non-hidden
    /// -- the same filter the web engine's own `budgetableAccountRows` uses.
    func budgetableAccountOptions() -> [(guid: Guid, name: String)] {
        func walk(_ nodes: [Account], into rows: inout [(guid: Guid, name: String)]) {
            for node in nodes {
                if node.accountType != "ROOT" && !node.placeholder && !node.hidden {
                    rows.append((guid: node.guid, name: node.name))
                }
                walk(node.children, into: &rows)
            }
        }
        var rows: [(guid: Guid, name: String)] = []
        walk(accounts, into: &rows)
        return rows.sorted { (left: (guid: Guid, name: String), right: (guid: Guid, name: String)) in
            left.name < right.name
        }
    }

    @discardableResult
    func saveBudget(_ draft: BudgetDraft) async -> Bool {
        guard let store else { return false }
        do {
            try await store.createBudget(draft, ids: ids)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func updateBudget(_ guid: Guid, with draft: BudgetEditDraft) async -> Bool {
        guard let store else { return false }
        do {
            try await store.updateBudget(guid, with: draft)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func delete(_ budget: Budget) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteBudget(budget.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Builds the whole accounts x periods grid for `budget` in one call,
    /// over every currently budgetable account.
    func budgetGrid(for budget: Budget) async -> BudgetGrid? {
        guard let store else { return nil }
        do {
            return try await store.budgetGrid(budget.guid, accountGuids: budgetableAccountOptions().map(\.guid))
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    /// One whole-grid save -- matching the web engine's own
    /// `updateBudgetAmountsRoute`, which the web PR chose over saving each
    /// cell separately.
    @discardableResult
    func saveBudgetAmounts(_ guid: Guid, edits: [BookStore.BudgetAmountEdit]) async -> Bool {
        guard let store else { return false }
        do {
            try await store.saveBudgetAmounts(guid, edits: edits)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Prices

    @discardableResult
    func savePrice(_ draft: PriceDraft) async -> Bool {
        guard let store else { return false }
        do {
            try await store.createPrice(draft, ids: ids)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func updatePrice(_ guid: Guid, with draft: PriceEditDraft) async -> Bool {
        guard let store else { return false }
        do {
            try await store.updatePrice(guid, with: draft)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func delete(_ price: Price) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deletePrice(price.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Statements

    /// Creates a Saldima statement (beginning/ending balance and
    /// statement date, against one account) -- see `StatementRow`'s own
    /// doc comment for why this isn't a real GnuCash object.
    /// `ImportStatementView`'s `commit()` is the one call site today:
    /// every import source converges there, and this runs right
    /// alongside the transactions it just posted. `createdAt` is read
    /// from the wall clock here, the same convention `voidTransaction`
    /// already uses at this same app-target layer (the portable
    /// `SaldimaCore`/`BookStore` layer below never reads it itself).
    ///
    /// Returns the new statement's guid (not just success/failure) so a
    /// caller with a statement image in hand -- `ImportStatementView`'s
    /// own PDF review, for the Audits feature -- can attach it via
    /// `saveStatementImage(_:statementGuid:)` with a real foreign key,
    /// instead of guessing at an association.
    @discardableResult
    func createStatement(
        accountGuid: Guid,
        periodStart: String,
        periodEnd: String,
        beginningBalance: Money,
        endingBalance: Money,
        source: String
    ) async -> Guid? {
        guard let store else { return nil }
        let formatter = ISO8601DateFormatter()
        do {
            let guid = try await store.createStatement(
                StatementDraft(
                    accountGuid: accountGuid,
                    periodStart: periodStart,
                    periodEnd: periodEnd,
                    beginningBalance: beginningBalance,
                    endingBalance: endingBalance,
                    source: source,
                    createdAt: formatter.string(from: Date())
                ),
                ids: ids
            )
            try await refresh()
            return guid
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    // MARK: - Receipts

    /// A receipt image's path is stored relative to the book's own
    /// directory (`setTransactionDocLink`), so it survives the sandbox
    /// container moving between launches; this is where that path resolves.
    private var receiptsDirectory: URL? {
        bookURL?.deletingLastPathComponent().appendingPathComponent("receipts")
    }

    /// Writes a captured receipt image and returns the relative path to
    /// hand to `post(receiptPath:)` or `attachReceipt`.
    private func saveReceiptImage(_ data: Data) throws -> String {
        guard let directory = receiptsDirectory else { throw BookStoreError.cannotOpen }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        SaldimaFileProtection.protect(directory)
        let name = "\(UUID().uuidString).jpg"
        try data.write(to: directory.appendingPathComponent(name), options: SaldimaFileProtection.completeAtomicWrite)
        return "receipts/\(name)"
    }

    /// Loads a transaction's attached receipt image bytes, if any.
    func receiptImageData(_ docLink: String) -> Data? {
        guard let directory = receiptsDirectory else { return nil }
        let fileName = (docLink as NSString).lastPathComponent
        return try? Data(contentsOf: directory.appendingPathComponent(fileName))
    }

    /// Captures a receipt as a new expense: a simple two-leg posting
    /// (debit the expense account, credit the payment account) with the
    /// receipt image attached via `post(receiptPath:)` -- "create an
    /// expense on the receipt screen."
    @discardableResult
    func postReceiptExpense(
        date: Date,
        description: String,
        amount: Money,
        expenseAccount: Guid,
        paymentAccount: Guid,
        imageData: Data
    ) async -> Bool {
        guard let store else { return false }
        do {
            let receiptPath = try saveReceiptImage(imageData)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            try await store.post(
                date: formatter.string(from: date),
                description: description,
                splits: [
                    StoredSplit(accountGuid: expenseAccount, value: amount),
                    StoredSplit(accountGuid: paymentAccount, value: amount.negated()),
                ],
                receiptPath: receiptPath,
                ids: ids
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Statements (imported bank-statement images, kept for audit/export)

    /// Statement images live in their own sibling directory next to the
    /// book, the same durability convention `receiptsDirectory` already
    /// uses for receipt photos. Found missing entirely while
    /// investigating the Audits feature: `ImportStatementView`'s
    /// reviewed PDF (`reviewPdfDocument`) was only ever held in SwiftUI
    /// `@State`, discarded the moment the import sheet dismissed --
    /// there was no durable statement storage of any kind before this.
    private var statementsDirectory: URL? {
        bookURL?.deletingLastPathComponent().appendingPathComponent("statements")
    }

    /// Persists an imported statement's source PDF bytes so it survives
    /// like a receipt photo does, attached to the real `Statement`
    /// record (`createStatement`'s own returned guid) it documents --
    /// not a guessed or temporary association. One statement has at
    /// most one saved image, named after `statementGuid` itself
    /// (`StatementAuditFilename`, `SaldimaCore`), so saving again for
    /// the same statement simply overwrites it.
    @discardableResult
    func saveStatementImage(_ data: Data, statementGuid: Guid) -> String? {
        guard let directory = statementsDirectory else { return nil }
        do {
            let url = try StatementAuditStorage.save(data, statementGuid: statementGuid, directory: directory)
            return "statements/\(url.lastPathComponent)"
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    /// Every persisted statement file, for the Audits screen --
    /// resolved against the real `Statement` records in `statements`
    /// by `SaldimaCore.auditEntries`, not just shown by filename.
    func statementFiles() -> [StatementAuditFile] {
        guard let directory = statementsDirectory else { return [] }
        return StatementAuditStorage.files(in: directory)
    }

    /// Loads one persisted statement file's bytes, for the Audits
    /// screen's share/export actions.
    func statementData(_ file: StatementAuditFile) -> Data? {
        try? Data(contentsOf: file.url)
    }

    func accountOptions() -> [(guid: Guid, name: String, depth: Int)] {
        func walk(_ nodes: [Account], depth: Int, into rows: inout [(Guid, String, Int)]) {
            for node in nodes where node.accountType != "ROOT" && !node.placeholder {
                rows.append((node.guid, node.name, depth))
                walk(node.children, depth: depth + 1, into: &rows)
            }
        }
        var rows: [(Guid, String, Int)] = []
        walk(accounts, depth: 0, into: &rows)
        return rows
    }

    /// BANK-type accounts eligible as a SimpleFIN link's target -- bank
    /// accounts only this round, no credit-card linking (explicit owner
    /// decision; SimpleFIN's own protocol has no account-type field at
    /// all, so restricting the *target* to BANK accounts is entirely this
    /// app's own policy).
    func bankAccountOptions() -> [(guid: Guid, name: String, depth: Int)] {
        func walk(_ nodes: [Account], depth: Int, into rows: inout [(Guid, String, Int)]) {
            for node in nodes where node.accountType == "BANK" && !node.placeholder {
                rows.append((node.guid, node.name, depth))
                walk(node.children, depth: depth + 1, into: &rows)
            }
        }
        var rows: [(Guid, String, Int)] = []
        walk(accounts, depth: 0, into: &rows)
        return rows
    }

    func clearError() {
        lastError = nil
    }

    // MARK: - Customers

    @discardableResult
    func saveCustomer(_ draft: CustomerDraft, editing customer: Customer?) async -> Bool {
        guard let store else { return false }
        do {
            if let customer {
                try await store.updateCustomer(customer.guid, with: draft)
            } else {
                try await store.createCustomer(draft, ids: ids)
            }
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func delete(_ customer: Customer) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteCustomer(customer.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Invoices

    @discardableResult
    func createInvoiceDraft(
        customer: Customer,
        invoiceNumber: String,
        dateOpened: Date
    ) async -> Guid? {
        guard let store else { return nil }
        do {
            let guid = try await store.createInvoiceDraft(
                customerGuid: customer.guid,
                invoiceNumber: invoiceNumber,
                dateOpened: Self.isoDate(dateOpened),
                ids: ids
            )
            try await refresh()
            return guid
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    @discardableResult
    func addInvoiceLine(
        to invoice: Invoice,
        date: Date,
        description: String,
        quantity: Money,
        unitPrice: Money,
        incomeAccount: Guid
    ) async -> Bool {
        guard let store else { return false }
        do {
            try await store.addInvoiceLine(
                invoice.guid,
                date: Self.isoDate(date),
                description: description,
                quantity: quantity,
                unitPrice: unitPrice,
                incomeAccountGuid: incomeAccount,
                ids: ids
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func deleteInvoiceLine(_ line: InvoiceLine, from invoice: Invoice) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteInvoiceLine(line.guid, invoiceGuid: invoice.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func deleteInvoiceDraft(_ invoice: Invoice) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteInvoiceDraft(invoice.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Posts a draft invoice: debits the chosen receivable account for the
    /// total and credits each line's income account, like desktop GnuCash's
    /// "Post Invoice". One-way -- a posted invoice is permanent ledger
    /// history and can no longer be edited or deleted. `dueDate`, when
    /// given, is stored as the posted transaction's real `"date-due"` slot
    /// (`BookStore.postInvoice`'s own doc comment) -- the owner's explicit
    /// "you MUST add due date to invoices!" instruction, backed by
    /// GnuCash's real due-date mechanism rather than a UI-only field.
    @discardableResult
    func postInvoice(_ invoice: Invoice, receivableAccount: Guid, postedDate: Date, dueDate: Date? = nil) async -> Bool {
        guard let store else { return false }
        do {
            try await store.postInvoice(
                invoice.guid,
                receivableAccountGuid: receivableAccount,
                postedDate: Self.isoDate(postedDate),
                dueDate: dueDate.map(Self.isoDate),
                ids: ids
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Vendors

    func saveVendor(_ draft: VendorDraft, editing vendor: Vendor?) async -> Bool {
        guard let store else { return false }
        do {
            if let vendor {
                try await store.updateVendor(vendor.guid, with: draft)
            } else {
                try await store.createVendor(draft, ids: ids)
            }
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func delete(_ vendor: Vendor) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteVendor(vendor.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    // MARK: - Bills

    @discardableResult
    func createBillDraft(
        vendor: Vendor,
        billNumber: String,
        dateOpened: Date
    ) async -> Guid? {
        guard let store else { return nil }
        do {
            let guid = try await store.createBillDraft(
                vendorGuid: vendor.guid,
                billNumber: billNumber,
                dateOpened: Self.isoDate(dateOpened),
                ids: ids
            )
            try await refresh()
            return guid
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    @discardableResult
    func addBillLine(
        to bill: Bill,
        date: Date,
        description: String,
        quantity: Money,
        unitPrice: Money,
        expenseAccount: Guid
    ) async -> Bool {
        guard let store else { return false }
        do {
            try await store.addBillLine(
                bill.guid,
                date: Self.isoDate(date),
                description: description,
                quantity: quantity,
                unitPrice: unitPrice,
                expenseAccountGuid: expenseAccount,
                ids: ids
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func deleteBillLine(_ line: BillLine, from bill: Bill) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteBillLine(line.guid, billGuid: bill.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    @discardableResult
    func deleteBillDraft(_ bill: Bill) async -> Bool {
        guard let store else { return false }
        do {
            try await store.deleteBillDraft(bill.guid)
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    /// Posts a draft bill: debits each line's expense account for its
    /// amount and credits the chosen payable account for the total, like
    /// desktop GnuCash's "Post Bill". One-way -- a posted bill is
    /// permanent ledger history and can no longer be edited or deleted.
    @discardableResult
    func postBill(_ bill: Bill, payableAccount: Guid, postedDate: Date) async -> Bool {
        guard let store else { return false }
        do {
            try await store.postBill(
                bill.guid,
                payableAccountGuid: payableAccount,
                postedDate: Self.isoDate(postedDate),
                ids: ids
            )
            try await refresh()
            return true
        } catch {
            lastError = Self.message(for: error)
            return false
        }
    }

    private static func isoDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func refresh() async throws {
        guard let store else { return }
        // "Check on open": every refresh (on open, and after every
        // mutation) recomputes due scheduled-transaction instances and
        // auto-posts the ones configured to auto-create, before anything
        // else here reads accounts/balances/transactions -- so a freshly
        // auto-posted instance is reflected in this same refresh.
        dueScheduledInstances = try await store.processDueScheduledTransactions(
            asOf: Self.isoDate(Date()),
            ids: ids
        )
        accounts = try await store.accounts()
        balances = try await store.balances()
        transactions = try await store.transactions()
        customers = try await store.customers()
        invoices = try await store.invoices()
        vendors = try await store.vendors()
        bills = try await store.bills()
        scheduledTransactions = try await store.scheduledTransactions()
        budgets = try await store.budgets()
        prices = try await store.prices()
        statements = try await store.statements()
        // `displayTotals`, not the raw `totals`, is what the account tree
        // and net-worth card should show: GnuCash's default reverse-
        // balance preference negates a credit-normal type (Liability,
        // Credit, Payable, Income, Equity) so a real balance reads
        // positive instead of negative.
        totals = try AccountRollup.displayTotals(accounts, balances: balances)
        if let currency = try await store.bookCurrency() {
            fraction = currency.fraction
            currencyCode = currency.code
        }
        let worth = try AccountRollup.netWorth(accounts, balances: balances)
        assets = worth.assets
        liabilities = worth.liabilities
        netAssets = worth.netAssets

        var income = Money.zero
        var expense = Money.zero
        func walk(_ nodes: [Account]) throws {
            for node in nodes {
                let balance = balances[node.guid] ?? .zero
                switch node.accountType {
                case "INCOME":
                    income = try Money.add(income, balance)
                case "EXPENSE":
                    expense = try Money.add(expense, balance)
                default:
                    break
                }
                try walk(node.children)
            }
        }
        try walk(accounts)
        profit = try Money.add(income, expense).negated()
    }

    private static func fileName(from name: String) -> String {
        let cleaned = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Saldima" : String(cleaned.prefix(80))
    }

    private static func documentsDirectory() throws -> URL {
        guard let url = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first else {
            throw BookWriterError.cannotCreate
        }
        // Default protection class for anything later created directly
        // here without its own explicit protection option; the book
        // files, and the `receipts`/`statements` subdirectories, also
        // set it explicitly on every write (belt-and-suspenders).
        SaldimaFileProtection.protect(url)
        return url
    }

    private static func message(for error: Error) -> String {
        switch error {
        case AccountEditError.invalidName:
            return "Enter a name of 200 characters or fewer."
        case AccountEditError.moveIntoSubtree:
            return "Choose a parent that is not this account or one of its children."
        case AccountEditError.accountHasChildren:
            return "Move or delete this account's children first."
        case AccountEditError.accountInUse:
            return "This account has postings and cannot be deleted."
        case AccountEditError.protectedAccount:
            return "The book root account cannot be changed."
        case AccountEditError.unknownAccount:
            return "That account is no longer in the book."
        case BookWriterError.alreadyExists:
            return "A book with that name is already on this device."
        case CustomerEditError.invalidName:
            return "Enter a name of 200 characters or fewer."
        case CustomerEditError.customerInUse:
            return "This client has invoices and cannot be deleted."
        case CustomerEditError.unknownCustomer:
            return "That client is no longer in the book."
        case InvoiceEditError.noLines:
            return "Add at least one line before posting."
        case InvoiceEditError.alreadyPosted:
            return "A posted invoice cannot be edited or deleted."
        case InvoiceEditError.unknownAccount:
            return "Choose an account that still exists."
        case InvoiceEditError.unknownCustomer, InvoiceEditError.unknownInvoice:
            return "That record is no longer in the book."
        case VendorEditError.invalidName:
            return "Enter a name of 200 characters or fewer."
        case VendorEditError.vendorInUse:
            return "This vendor has bills and cannot be deleted."
        case VendorEditError.unknownVendor:
            return "That vendor is no longer in the book."
        case BillEditError.noLines:
            return "Add at least one line before posting."
        case BillEditError.alreadyPosted:
            return "A posted bill cannot be edited or deleted."
        case BillEditError.unknownAccount:
            return "Choose an account that still exists."
        case BillEditError.unknownVendor, BillEditError.unknownBill:
            return "That record is no longer in the book."
        case JournalError.invalidDate:
            return "Enter a valid date."
        case JournalError.missingReconcileDate:
            return "A reconcile date is required to mark a split reconciled."
        case JournalError.unknownSplit, JournalError.unknownTransaction:
            return "That split is no longer in the book."
        case JournalError.blankVoidReason:
            return "Enter a reason to void this transaction."
        case JournalError.alreadyVoided:
            return "This transaction is already voided."
        case JournalError.notVoided:
            return "This transaction isn't voided."
        case ScheduledTransactionError.invalidName:
            return "Enter a name of 200 characters or fewer."
        case ScheduledTransactionError.tooFewSplits:
            return "Use at least two template splits."
        case ScheduledTransactionError.unbalanced:
            return "The template splits must sum to zero."
        case ScheduledTransactionError.unknownAccount:
            return "Choose an account that still exists."
        case ScheduledTransactionError.invalidRecurrence:
            return "Enter a valid start date and recurrence."
        case ScheduledTransactionError.unknownScheduledTransaction:
            return "That schedule is no longer in the book."
        case BudgetError.invalidName:
            return "Enter a name."
        case BudgetError.invalidPeriodCount:
            return "Enter a whole number of periods, 1 or more."
        case BudgetError.invalidPeriodIndex, BudgetError.recurrenceExhausted:
            return "That budget period is invalid."
        case BudgetError.unknownBudget:
            return "That budget is no longer in the book."
        case PriceError.invalidDate:
            return "Enter a valid date."
        case PriceError.unknownPrice:
            return "That price is no longer in the book."
        case StatementError.unknownAccount:
            return "Choose an account that still exists."
        case StatementError.invalidDate:
            return "Enter a valid statement date."
        case StatementError.periodEndBeforeStart:
            return "The statement date can't be before its period starts."
        default:
            return error.localizedDescription
        }
    }
}
