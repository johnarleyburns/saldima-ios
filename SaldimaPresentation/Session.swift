// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Everything that exists only while the book is open. Locking lets go of it.
@MainActor
public final class Session {
    public let overview: OverviewModel
    public let books: BooksModel
    public let review: ReviewModel
    public let bank: BankModel
    public let receipts: ReceiptsModel
    public let business: BusinessModel
    public let plans: PlansModel
    public let budgets: BudgetModel
    public let prices: PricesModel
    public let securities: SecuritiesModel
    public let quotes: QuotesModel
    public let find: FindModel
    public let ask: AskModel
    public let help: HelpBook
    /// What a bank wants to know while it is asked.
    public let talk = BankTalkModel()
    public let tools: any ToolCaller
    private let local: LocalBook

    public let savedReports: SavedReportsModel
    public let reportFiles: ReportFilesModel

    let cache: SecureCache
    private let phone: PhoneBooks
    private let clock: any Clock
    private let when: WhenText
    private let ids: any IDGenerator
    private let pages: any StatementPages

    init(secret: Secret, parts: AppParts) {
        clock = parts.clock
        when = parts.when
        ids = parts.ids
        pages = parts.pages
        phone = parts.books
        cache = SecureCache(
            files: parts.files, cryptography: parts.cryptography, clock: parts.clock, key: secret.cacheKey)
        local = LocalBook(
            books: parts.books, transport: parts.transport, keys: parts.bankKeys, clock: parts.clock, ids: parts.ids,
            when: parts.when, asker: talk, registration: parts.germanBanks, wait: parts.wait)
        tools = local
        overview = OverviewModel(
            tools: tools, cache: cache, clock: parts.clock, when: parts.when)
        books = BooksModel(tools: tools, overview: overview)
        review = ReviewModel(
            tools: tools, overview: overview, clock: parts.clock, when: parts.when)
        bank = BankModel(
            tools: tools, overview: overview, review: review, clock: parts.clock, when: parts.when, germanBanks: parts.germanBanks.isEmpty ? nil : parts.germanBankList)
        receipts = ReceiptsModel(
            tools: tools, overview: overview, cache: cache, clock: parts.clock, ids: parts.ids, when: parts.when)
        business = BusinessModel(
            tools: tools, overview: overview, clock: parts.clock, ids: parts.ids, when: parts.when
        ) { [overview, review] in
            await overview.refreshAfterChange()
            // One more or one less that a deposit can pay.
            if review.isKnown { await review.loadAgain() }
        }
        plans = PlansModel(tools: tools, overview: overview, clock: parts.clock, when: parts.when)
        budgets = BudgetModel(tools: tools, overview: overview, clock: parts.clock, ids: parts.ids, when: parts.when)
        savedReports = SavedReportsModel(tools: tools, clock: parts.clock, ids: parts.ids, when: parts.when)
        reportFiles = ReportFilesModel(tools: tools)
        securities = SecuritiesModel(tools: tools) { [overview] in await overview.refreshAfterChange() }
        prices = PricesModel(tools: tools, clock: parts.clock, ids: parts.ids, when: parts.when) { [overview] in await overview.refreshAfterChange() }
        quotes = QuotesModel(
            tools: tools, transport: parts.transport, secret: parts.quoteSecret, books: parts.books, clock: parts.clock, when: parts.when, pause: parts.pause
        ) { [overview, prices] in
            await overview.refreshAfterChange()
            if prices.isKnown { await prices.load() }
        }
        find = FindModel(tools: tools, overview: overview, saved: savedReports, help: parts.help, clock: parts.clock, when: parts.when)
        ask = AskModel(tools: tools, overview: overview, clock: parts.clock, when: parts.when)
        help = parts.help
        review.openDocuments = { [business] in business.open($0) }
        review.onPaid = { [business] in await business.load() }
        plans.onChange = { [weak self] in await self?.bookChanged() }
    }

    /// The file outside has something new.
    func takeIn(_ file: Data) async throws {
        try await local.replaceBook(with: file)
        await overview.refreshAfterChange()
        await review.load()
        await business.load()
        await plans.load()
        await budgets.load()
        await quotes.load()
        if receipts.isKnown { await receipts.load() }
    }

    /// Another book was opened, added or removed.
    func showOpenBook() async {
        find.startOver()
        ask.startOver()
        await overview.startOver()
        await books.load()
        await business.load()
        await plans.load()
        await budgets.load()
        await quotes.load()
    }

    /// The open book and its receipts as one file, or nil if it cannot be read.
    public func copyToKeep() async -> (name: String, data: Data)? {
        guard let book = phone.open else { return nil }
        let (phone, clock) = (phone, clock)
        let data = await Task.detached { try? phone.archive(book.id, clock: clock) }.value
        return data.map { (book.name, $0) }
    }

    public func activity(of account: Overview.Account) -> ActivityModel {
        ActivityModel(
            account: account, tools: tools, cache: cache, clock: clock, when: when)
    }

    public func report(_ report: ReportName, of account: Guid? = nil) -> ReportModel { ReportModel(report, of: account, tools: tools, clock: clock, when: when) }

    public func report(_ report: ReportFileCard.Report, in file: ReportFileCard) -> FileReportModel { FileReportModel(file, report, tools: tools, clock: clock, when: when) }

    public func report(_ saved: SavedReport) -> ReportModel {
        let model = report(saved.report)
        model.settings = saved.settings
        model.savedAs(saved)
        return model
    }

    /// Several on one page. Nil begins a new one.
    public func several(_ page: SavedReport?) -> SeveralReportsModel {
        SeveralReportsModel(page, saves: savedReports, ids: ids) { [tools, clock, when] in ReportModel($0, tools: tools, clock: clock, when: when) }
    }

    public func vatPlaces() -> VatPlacesModel { VatPlacesModel(tools: tools) { [weak self] in await self?.bookChanged() } }

    public func taxReturn() -> TaxReturnModel {
        TaxReturnModel(tools: tools) { [weak self] in await self?.bookChanged() }
    }

    public func lots(of account: Overview.Account) -> LotsModel { LotsModel(account, tools: tools, when: when) { [weak self] in await self?.bookChanged() } }

    public func depreciation() -> DepreciationModel {
        DepreciationModel(tools: tools, overview: overview, clock: clock, ids: ids, when: when) { [weak self] in await self?.bookChanged() }
    }

    public func statement(_ kind: StatementModel.Kind) -> StatementModel {
        StatementModel(kind, tools: tools, clock: clock, when: when)
    }

    public func transaction(_ header: TransactionHeader) -> TransactionModel {
        TransactionModel(header, tools: tools, clock: clock, ids: ids, when: when) { [weak self] in
            await self?.bookChanged()
        }
    }

    public func trade(in account: Overview.Account) -> TradeModel {
        TradeModel(of: account, tools: tools, overview: overview, clock: clock, ids: ids, when: when) { [weak self] in await self?.bookChanged() }
    }

    /// For one payment, or for whichever of an account.
    public func checks(for transaction: Guid) -> CheckModel { CheckModel(transaction: transaction, tools: tools, ids: ids, when: when) }
    public func checks(of account: Guid) -> CheckModel { CheckModel(account: account, tools: tools, ids: ids, when: when) }

    public func bookCheck() -> BookCheckModel { BookCheckModel(tools: tools, overview: overview, when: when) { [weak self] in await self?.bookChanged() } }

    public func transfer() -> TransferModel {
        TransferModel(tools: tools, overview: overview, clock: clock, ids: ids, when: when) { [weak self] in await self?.bookChanged() }
    }

    public func yearClosing() -> YearClosingModel {
        YearClosingModel(tools: tools, overview: overview, clock: clock, when: when) { [weak self] in await self?.bookChanged() }
    }

    public func newAccount(in parent: Overview.Account? = nil) -> AccountFormModel {
        AccountFormModel(in: parent, tools: tools, overview: overview, clock: clock, when: when) { [weak self] in await self?.bookChanged() }
    }

    public func form(for account: Overview.Account) -> AccountFormModel {
        AccountFormModel(changing: account, tools: tools, overview: overview, clock: clock, when: when) { [weak self] in await self?.bookChanged() }
    }

    public func bookRules() -> BookRulesModel { BookRulesModel(tools: tools) { [weak self] in await self?.bookChanged() } }

    public func listExport() -> ListExportModel { ListExportModel(tools: tools, bookName: overview.bookName ?? "", clock: clock, when: when) }

    public func listImport() -> ListImportModel {
        ListImportModel(tools: tools, when: when) { [weak self] in
            await self?.bookChanged()
            if self?.business.isKnown == true { await self?.business.load() }
            if self?.prices.isKnown == true { await self?.prices.load() }
        }
    }

    /// The form for something new, from the front page or from one account.
    public func newEntry(in account: Overview.Account? = nil) -> EntryModel {
        EntryModel(
            in: account, tools: tools, overview: overview, cache: cache, clock: clock, ids: ids, when: when
        ) { [weak self] in await self?.bookChanged() }
    }

    /// Makes changes that an assistant proposed and somebody agreed to.
    public func make(_ moves: [ProposedMove]) async { await ask.make(moves) { [weak self] in await self?.bookChanged() } }

    /// What an assistant proposed, to look at and to save.
    public func entry(proposed: ProposedEntry) -> EntryModel {
        let entry = newEntry()
        entry.start(proposed)
        return entry
    }

    /// What a statement has and the book does not, such as a fee or interest.
    public func entry(missingIn model: ReconcileModel) -> EntryModel? {
        guard let missing = model.missing else { return nil }
        let entry = newEntry(in: model.account)
        entry.start(missing.amount, comesIn: missing.comesIn, on: when.dayOf(missing.date))
        return entry
    }

    /// The payment of a card that was just reconciled. Which account pays is left to the person.
    public func entry(paying model: ReconcileModel) -> EntryModel? {
        guard let due = model.due else { return nil }
        let entry = newEntry()
        entry.start(paying: due.amount, to: model.account.id, text: say("Payment to \(model.account.name)"))
        return entry
    }

    /// The same form for what `model` shows. Nil while that cannot be changed.
    public func entry(changing model: TransactionModel) -> EntryModel? {
        guard model.canChange, let transaction = model.transaction else { return nil }
        return EntryModel(changing: transaction, tools: tools, overview: overview, cache: cache, ids: ids, when: when) { [weak self] in
            await model.reload()
            await self?.bookChanged()
        }
    }

    /// A new entry like the one that `model` shows, with today's date.
    public func copy(of model: TransactionModel) -> EntryModel? {
        guard let transaction = model.transaction, !transaction.voided else { return nil }
        return EntryModel(
            copying: transaction, tools: tools, overview: overview, cache: cache, clock: clock, ids: ids, when: when
        ) { [weak self] in await self?.bookChanged() }
    }

    /// The same form for something that happens again and again.
    public func newPlan() -> EntryModel {
        EntryModel(
            in: nil, repeats: RepeatModel(when: when), tools: tools, overview: overview, cache: cache, clock: clock, ids: ids, when: when
        ) { [weak self] in await self?.plansChanged() }
    }

    /// A plan for more like the one that `model` shows.
    public func plan(like model: TransactionModel) -> EntryModel? {
        guard let transaction = model.transaction, !transaction.voided else { return nil }
        return EntryModel(
            copying: transaction, repeats: RepeatModel(when: when), tools: tools, overview: overview, cache: cache, clock: clock, ids: ids, when: when
        ) { [weak self] in await self?.plansChanged() }
    }

    public func plan(changing plan: Plan) -> EntryModel {
        EntryModel(planned: plan, tools: tools, overview: overview, cache: cache, ids: ids, when: when) { [weak self] in await self?.plansChanged() }
    }

    private func plansChanged() async {
        await plans.enterAutomatic()
        await plans.load()
    }

    /// Statements from the bank's own site. `account` is where it was asked for.
    public func importing(to account: Guid? = nil) -> ImportModel {
        ImportModel(to: account, tools: tools, overview: overview, clock: clock, when: when, pages: pages,
            readings: phone.open.map { Readings(books: phone, book: $0.id) }) { [weak self] in
            guard let self else { return }
            await self.review.load()
            await self.overview.refreshAfterChange()
        }
    }

    public func statements() -> StatementsModel {
        StatementsModel(tools: tools, review: review, clock: clock, when: when) { [weak self] in await self?.bookChanged() }
    }

    public func startingAccounts() -> StartingAccountsModel {
        StartingAccountsModel(tools: tools) { [weak self] in
            // Nothing happened in them yet, and they are what one wants to see.
            self?.overview.showsAll = true
            await self?.bookChanged()
        }
    }

    public func links() -> LinksModel { LinksModel(tools: tools, overview: overview, business: business, clock: clock, when: when) }

    public func reconciling(_ account: Overview.Account) -> ReconcileModel {
        ReconcileModel(account, tools: tools, clock: clock, when: when) { [weak self] in await self?.bookChanged() }
    }

    private func bookChanged() async {
        await overview.refreshAfterChange()
        // A payment is a transaction like any other.
        if business.isUsed { await business.load() }
        if budgets.isUsed { await budgets.load() }
        if receipts.isKnown { await receipts.load() }
    }
}

/// What the app target has to supply.
public struct AppParts: Sendable {
    let books: PhoneBooks
    let transport: any HTTPTransport
    let bankKeys: any BankKeys
    let vault: any SecretVault
    let files: any CacheFiles
    let cryptography: any Cryptography
    let clock: any Clock
    let ids: any IDGenerator
    let when: WhenText
    let backupFolder: any BackupFolder
    let outsideFile: any OutsideFile
    let backupPassword: any BackupPassword
    let assistantSecret: any AssistantSecret
    let quoteSecret: any AssistantSecret
    let tips: any TipStore
    /// Between two questions to a service that wants to be asked slowly.
    let pause: @Sendable () async -> Void
    let pages: any StatementPages
    /// This app's registration for German banks, or nothing.
    let germanBanks: String
    let germanBankList: GermanBankList
    /// Seconds between two questions to a bank.
    let wait: @Sendable (Int) async throws -> Void
    let apple: (any Assistant)?
    let help: HelpBook
    let passwordWork: Int

    public init(
        books: PhoneBooks, transport: any HTTPTransport, bankKeys: any BankKeys, vault: any SecretVault,
        files: any CacheFiles, outsideFile: any OutsideFile, backupFolder: any BackupFolder, backupPassword: any BackupPassword,
        assistantSecret: any AssistantSecret, quoteSecret: any AssistantSecret, pause: @escaping @Sendable () async -> Void, pages: any StatementPages, germanBanks: String = "", germanBankList: GermanBankList = GermanBankList(), wait: @escaping @Sendable (Int) async throws -> Void = { _ in }, apple: (any Assistant)? = nil, help: HelpBook = HelpBook(),
        cryptography: any Cryptography, clock: any Clock, ids: any IDGenerator = SystemIDGenerator(),
        when: WhenText = WhenText(), passwordWork: Int = 16, tips: any TipStore = NoTips()
    ) {
        self.tips = tips
        self.backupFolder = backupFolder
        self.outsideFile = outsideFile
        self.backupPassword = backupPassword
        self.assistantSecret = assistantSecret
        self.quoteSecret = quoteSecret
        self.pause = pause
        self.pages = pages
        self.germanBanks = germanBanks
        self.germanBankList = germanBankList
        self.wait = wait
        self.apple = apple
        self.help = help
        self.passwordWork = passwordWork
        self.books = books
        self.transport = transport
        self.bankKeys = bankKeys
        self.vault = vault
        self.files = files
        self.cryptography = cryptography
        self.clock = clock
        self.ids = ids
        self.when = when
    }
}
