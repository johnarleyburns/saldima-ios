// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Answers what the screens ask from the book on this phone. The rules are the
/// ones the hosted service used, so the numbers are the same.
public actor LocalBook: ToolCaller {
    private static let receiptWindowDays = 3

    let books: PhoneBooks
    let clock: any Clock
    let ids: any IDGenerator
    let transport: any HTTPTransport
    let keys: any BankKeys
    /// Asks the person when a bank wants something confirmed. Without one, such a bank cannot be asked.
    let asker: (any BankAsker)?
    /// Of this app, for German banks. Empty when the build has none.
    let registration: String
    /// Seconds between two questions to a bank.
    let wait: @Sendable (Int) async throws -> Void
    /// The last setup token, and what it became, while nothing is linked to it.
    var claimed: (token: String, book: String, connection: Guid)?
    /// Decisions about bank transactions are being saved.
    var isRecording = false
    let when: WhenText
    private var current: (id: String, store: BookStore)?

    public init(
        books: PhoneBooks, transport: any HTTPTransport, keys: any BankKeys, clock: any Clock, ids: any IDGenerator,
        when: WhenText, asker: (any BankAsker)? = nil, registration: String = "", wait: @escaping @Sendable (Int) async throws -> Void = { _ in }
    ) {
        (self.asker, self.registration, self.wait) = (asker, registration, wait)
        self.books = books
        self.transport = transport
        self.keys = keys
        self.clock = clock
        self.ids = ids
        self.when = when
    }

    public func callWithImages<Call: ToolCall>(
        _ call: Call
    ) async throws -> (reply: Call.Reply, images: [ToolImage]) {
        let (answer, images) = try await answer(to: call)
        guard let reply = answer as? Call.Reply else { throw ClientError.badReply }
        return (reply, images)
    }

    private func answer(to call: any ToolCall) async throws -> (any Sendable, [ToolImage]) {
        switch call {
        case is GetOverview: return (try await overview(), [])
        case let call as GetAccountActivity: return (try await activity(call), [])
        case let call as GetStatement: return (try await statement(call), [])
        case let call as GetTransaction: return (try await transaction(call.transactionId), [])
        case let call as SearchTransactions: return (try await search(call), [])
        case is ListBooks: return (try await listBooks(), [])
        case let call as SwitchBook: return (try await switchBook(call.bookId), [])
        case let call as GetReceipt: return try await receipt(of: call.transactionId)
        case let call as CreateReceipt: return (try await createReceipt(call), [])
        case let call as AttachReceipt: return (try await attachReceipt(call), [])
        case let call as CreateEntry: return (try await createEntry(call), [])
        case let call as ChangeEntry: return (try await changeEntry(call), [])
        case let call as DeleteEntry: return (try await deleteEntry(call.transactionId), [])
        case let call as VoidEntry: return (try await voidEntry(call), [])
        case let call as ReverseEntry: return (try await reverseEntry(call), [])
        case let call as UnvoidEntry: return (try await unvoidEntry(call.transactionId), [])
        case is ListBudgets: return (try await budgets(), [])
        case let call as GetBudget: return (try await budget(call), [])
        case let call as RunBudget: return (try await budgetReport(call), [])
        case let call as CreateBudget: return (try await createBudget(call), [])
        case let call as ChangeBudget: return (try await changeBudget(call), [])
        case let call as DeleteBudget: return (try await deleteBudget(call.id), [])
        case let call as FillBudget: return (try await fillBudget(call), [])
        case let call as PlanAmount: return (try await planAmount(call), [])
        case is ListPrices: return (try await listPrices(), [])
        case is ListQuotes: return (try await listQuotes(), [])
        case let call as SetQuoted: return (try await setQuoted(call), [])
        case let call as SaveQuotes: return (try await saveQuotes(call), [])
        case let call as GetRate: return (try await rate(call), [])
        case let call as SavePrice: return (try await savePrice(call), [])
        case let call as GetHolding: return (try await holding(call), [])
        case let call as RecordTrade: return (try await recordTrade(call), [])
        case let call as GetAccount: return (try await getAccount(call.id), [])
        case let call as SaveAccount: return (try await saveAccount(call), [])
        case let call as NumberAccounts: return (try await numberAccounts(call), [])
        case let call as PassOnToAccounts: return (try await passOn(call), [])
        case let call as RemoveAccount: return (try await removeAccount(call), [])
        case let call as ExportList: return (try await exportList(call), [])
        case is ExportAccounts: return (try await exportAccounts(), [])
        case let call as TakeList: return (try await takeList(call), [])
        case let call as SetLink: return (try await setLink(call), [])
        case is GetBookRules: return (try await bookRules(), [])
        case let call as SetBookRules: return (try await setBookRules(call), [])
        case is ListSecurities: return (try await listSecurities(), [])
        case let call as SaveSecurity: return (try await saveSecurity(call), [])
        case let call as RemoveSecurity: return (try await removeSecurity(call), [])
        case let call as DeleteOldPrices: return (try await deleteOldPrices(call), [])
        case let call as DeletePrice: return (try await deletePrice(call), [])
        case let call as SetTrading:
            let store = try opened().store
            try await saving { try await store.setTradingAccounts(call.isOn) }
            return (SetTrading.Reply(), [])
        case is ListPlans: return (try await plans(), [])
        case let call as SavePlan: return (try await savePlan(call), [])
        case let call as DeletePlan: return (try await deletePlan(call.id), [])
        case let call as EnterPlanned: return (try await enterPlanned(call), [])
        case is EnterAutomatic: return (try await enterAutomatic(), [])
        case is ListBankLinks: return (try await listBankLinks(), [])
        case let call as ClaimSimplefinToken: return (try await claim(call.setupToken), [])
        case let call as RunReport: return (try await report(call), [])
        case let call as RunLedger: return (try await ledger(call), [])
        case let call as RunChart: return (try await chart(call), [])
        case let call as RunParty: return (try await party(call), [])
        case let call as RunPortfolio: return (try await portfolio(call), [])
        case let call as GetLots: return (try await lots(call.account), [])
        case let call as SaveLot: return (try await saveLot(call), [])
        case let call as DeleteLot: return (try await deleteLot(call), [])
        case let call as PutIntoLot: return (try await putIntoLot(call), [])
        case let call as MakeShareLots: return (try await makeLots(call), [])
        case let call as RunShareLots: return (try await shareLots(call), [])
        case let call as RunAverageCost: return (try await averageCost(call), [])
        case let call as GetChecks: return (try await checks(call), [])
        case let call as SaveCheckChoices: return (try await saveChecks(call), [])
        case let call as CheckBook: return (try await checkBook(call), [])
        case is AuditBook: return (try await audit(), [])
        case let call as SetFine: return (try await setFine(call), [])
        case let call as MoveSides: return (try await moveSides(call), [])
        case let call as GetYearClosing: return (try await yearClosing(call.on), [])
        case let call as CloseYear: return (try await closeYear(call), [])
        case let call as ReopenYear: return (try await reopenYear(call.on), [])
        case is ListSavedReports: return (try listSavedReports(), [])
        case let call as SaveReport: return (try await saveReport(call), [])
        case is ListReportFiles: return (try listReportFiles(), [])
        case let call as AddReportFiles: return (try await addReportFiles(call), [])
        case let call as DeleteReportFile: return (try await deleteReportFile(call.id), [])
        case let call as GetFileReport: return (try await fileReport(call.file, call.report), [])
        case let call as ChooseFileReport: return (try await chooseFileReport(call), [])
        case let call as DeleteSavedReport: return (try await deleteSavedReport(call.id), [])
        case let call as RunAging: return (try await aging(call), [])
        case let call as RunCustomers: return (try await customers(call), [])
        case is GetTaxReturn: return (try await taxReturn(), [])
        case let call as SaveTaxFiler: return (try await saveTaxFiler(call), [])
        case let call as SaveTaxPlace: return (try await saveTaxPlace(call), [])
        case let call as SaveTaxPlaces: return (try await saveTaxPlaces(call.places), [])
        case let call as SaveTaxSettings: return (try await saveTaxSettings(call.settings), [])
        case let call as SaveRentalHouse: return (try await saveRentalHouse(call.house), [])
        case let call as DeleteRentalHouse: return (try await deleteRentalHouse(call.number), [])
        case let call as ListAssets: return (try await assets(call.year), [])
        case let call as SaveAsset: return (try await saveAsset(call.asset), [])
        case let call as DeleteAsset: return (try await deleteAsset(call.id), [])
        case let call as EnterDepreciation: return (try await enterDepreciation(call.year), [])
        case is GuessTaxPlaces: return (try await guessTaxPlaces(), [])
        case let call as RunTaxReturn: return (try await runTaxReturn(call), [])
        case is ExportDatabase: return (try await exportDatabase(), [])
        case is GetVatPlaces: return (try await vatPlaces(), [])
        case let call as SaveVatPlace: return (try await saveVatPlace(call), [])
        case let call as RunGermanVat: return (try await runGermanVat(call), [])
        case let call as AddStatement: return (try await addStatement(call), [])
        case let call as GetReconciliation: return (try await reconciliation(call), [])
        case let call as ListBusiness: return (try await business(call.kind), [])
        case let call as SaveDocument: return (try await saveDocument(call), [])
        case let call as LinkDocument: return (try await linkDocument(call), [])
        case let call as MoveDocument: return (try await moveDocument(call), [])
        case let call as PayDocument: return (try await pay(call), [])
        case let call as TakeBackPayment: return (try await takeBack(call.paymentId), [])
        case let call as SetCashBasis: return (try await setCashBasis(call.isCash), [])
        case let call as ListPossiblePayments: return (try await possiblePayments(call.documentId), [])
        case let call as SaveTerms: return (try await saveTerms(call), [])
        case let call as SaveJob: return (try await saveJob(call), [])
        case let call as SaveBusinessRules: return (try await saveBusinessRules(call.rules), [])
        case let call as SaveBusinessCard: return (try await saveBusinessCard(call.card), [])
        case let call as SavePageChoices: return (try await savePage(call.page), [])
        case let call as UseAhead: return (try await useAhead(call), [])
        case let call as UseCredit: return (try await useCredit(call), [])
        case let call as SaveTaxRate: return (try await saveTaxRate(call), [])
        case let call as SavePartner: return (try await savePartner(call), [])
        case let call as ImportDocuments: return (try await importDocuments(call), [])
        case is ListStatements: return (try await listStatements(), [])
        case let call as FinishStatement: return (try await finishStatement(call.id), [])
        case let call as SetAside: return (try setAside(goBack: call.goBack), [])
        case let call as Reconcile: return (try await reconcile(call), [])
        case let call as AddBankAccount: return (try await addBankAccount(call), [])
        case let call as CreateBankLink: return (try await createLink(call), [])
        case let call as DeleteBankLink: return (try await deleteLink(call.linkId), [])
        case let call as ConnectGermanBank: return (try await connectGerman(call), [])
        case let call as SyncBankLinks: return (try await sync(call.linkIds), [])
        case let call as ListPendingBankTransactions: return (try await listPending(call), [])
        case let call as CommitPendingBankTransactions: return (try await commit(call), [])
        default: throw ClientError.notOffered
        }
    }

    // MARK: Which book

    func opened() throws -> (id: String, store: BookStore) {
        guard let id = books.open?.id else {
            throw ToolFailure(code: .notFound, message: say("There is no book on this iPhone."), retryable: false)
        }
        if let current, current.id == id { return current }
        current = nil
        do {
            let opened = (id: id, store: try BookStore(url: books.file(of: id)))
            current = opened
            return opened
        } catch {
            throw ToolFailure(
                code: .internal, message: say("This book could not be read. Nothing in it was changed."), retryable: true)
        }
    }

    /// Nothing of the old one stays in memory, or it would be saved over the new one.
    func replaceBook(with file: Data) throws {
        guard let id = books.open?.id else { return }
        current = nil
        try books.replace(id, with: file)
    }

    func currency(of store: BookStore) async throws -> String {
        try await store.bookCurrency()?.code ?? "USD"
    }

    private func listBooks() async throws -> ListBooks.Reply {
        let open = books.open?.id
        let currency = try await currency(of: opened().store)
        return ListBooks.Reply(books: try books.all.map { book in
            guard let added = Instant(book.addedAt.formatted(.iso8601)) else { throw ClientError.badReply }
            return BookSummary(
                bookId: book.id, name: book.name, templateId: "", template: "", currency: currency,
                createdAt: added, active: book.id == open)
        })
    }

    private func switchBook(_ id: String) async throws -> SwitchBook.Reply {
        guard let book = books.all.first(where: { $0.id == id }) else {
            throw ToolFailure(code: .notFound, message: say("That book is no longer on this iPhone."), retryable: false)
        }
        try books.setOpen(id)
        return SwitchBook.Reply(
            bookId: id, name: book.name, templateId: "", template: "", currency: try await currency(of: opened().store))
    }

    // MARK: The whole book

    private func overview() async throws -> Overview {
        let (id, store) = try opened()
        let accounts = Self.flat(try await store.accounts())
        let foreign = try await store.foreignAccounts()
        let book = foreign.isEmpty ? nil : try await store.reportBook()
        let transactions = if let book { book.entries } else { try await store.transactions() }
        let closing = try await store.closingTransactions()
        let currency = try await currency(of: store), colors = try await store.accountColors()
        // Without its banks, the book itself can still be shown.
        let bank = (try? record(of: id)) ?? BankRecord()
        let links = Dictionary(bank.links.map { ($0.account, $0) }, uniquingKeysWith: { first, _ in first })
        let now = clock.now()
        let today = when.dayOf(now).rawValue
        let yearStart = "\(today.prefix(4))-01-01"

        var own: [Guid: Money] = [:], due: [Guid: Money] = [:], year: [Guid: Money] = [:], latest: [Guid: String] = [:], reconciled: [Guid: String] = [:]
        for transaction in transactions {
            let day = String(transaction.date.prefix(10))
            let countsThisYear = day >= yearStart && day <= today && !closing.contains(transaction.guid)
            for split in transaction.splits {
                let account = split.accountGuid
                if day <= today { latest[account] = max(latest[account] ?? "", day) }
                if split.reconcileState == "y", let on = split.reconcileDate?.prefix(10) {
                    reconciled[account] = max(reconciled[account] ?? "", String(on))
                }
                // In its own unit, where that is another one.
                let value = foreign[account].map { unit in split.guid.flatMap { unit.amounts[$0] } ?? .zero } ?? split.value
                own[account] = try Self.sum(own[account] ?? .zero, value)
                // What is dated later is in the account, but not in today's balance sheet.
                if day <= today { due[account] = try Self.sum(due[account] ?? .zero, value) }
                if countsThisYear { year[account] = try Self.sum(year[account] ?? .zero, value) }
            }
        }

        // Other currencies and shares, at the price nearest to today.
        let worthOwn = try book?.worth(of: own.filter { foreign[$0.key] != nil }, on: today) ?? [:]
        let worthDue = try book?.worth(of: due.filter { foreign[$0.key] != nil }, on: today) ?? [:]
        let worthYear = try book?.worth(of: year.filter { foreign[$0.key] != nil }, on: today) ?? [:]
        func unit(_ id: Guid) -> String { foreign[id]?.code ?? currency }
        var totals: [Guid: Money] = [:]
        // Children come after their parents, so going backwards adds them up.
        for (account, _) in accounts.reversed() {
            let total = try Self.sum(totals[account.guid] ?? .zero, own[account.guid] ?? .zero)
            totals[account.guid] = total
            if let parent = account.parentGuid, unit(parent) == unit(account.guid) {
                totals[parent] = try Self.sum(totals[parent] ?? .zero, total)
            } else if let parent = account.parentGuid, foreign[parent] == nil, let worth = worthOwn[account.guid] {
                totals[parent] = try Self.sum(totals[parent] ?? .zero, worth)
            }
        }

        var allAssets = Money.zero, allLiabilities = Money.zero
        var groups = Groups()
        var isComplete = true
        for (account, _) in accounts {
            let kind = Kind(account.accountType)
            let isForeign = foreign[account.guid] != nil
            if isForeign, worthDue[account.guid] == nil, let held = due[account.guid], held.num != 0 { isComplete = false }
            let now = (isForeign ? worthDue : due)[account.guid] ?? .zero
            if kind == .asset { allAssets = try Self.sum(allAssets, now) }
            if kind == .liability { allLiabilities = try Self.sum(allLiabilities, now.negated()) }
            try groups.add(now, (isForeign ? worthYear : year)[account.guid] ?? .zero, kind: kind, name: account.name)
        }

        let limits = try await store.balanceLimits()
        var places: [Guid: Overview.Account.LimitPlace] = [:]
        for (account, _) in accounts {
            guard let limit = limits[account.guid] else { continue }
            var now = due[account.guid] ?? .zero
            if limit.includesInside {
                for (inside, _) in Self.flat(account.children) {
                    // What is in something else counts at its price.
                    let worth = unit(inside.guid) == unit(account.guid) ? due[inside.guid] : foreign[account.guid] == nil ? worthDue[inside.guid] : nil
                    now = try Self.sum(now, worth ?? .zero)
                }
            }
            guard let place = limit.place(of: now) else { continue }
            // More of a debt is less in the book.
            places[account.guid] = (place == .above) != Kind(account.accountType).isCreditNormal ? .above : .below
        }

        return Overview(
            contractVersion: Contract.version,
            book: .init(id: id, name: books.open?.name ?? "", currency: currency),
            asOf: when.dayOf(now),
            generatedAt: try instant(now),
            totals: .init(
                assets: try Self.cents(allAssets), liabilities: try Self.cents(allLiabilities),
                netWorth: try Self.cents(try Self.sum(allAssets, allLiabilities.negated())), complete: isComplete),
            summary: .init(
                assets: try Self.cents(groups.assets), liabilities: try Self.cents(groups.liabilities),
                equity: try Self.cents(groups.equity), income: try Self.cents(groups.income),
                expenses: try Self.cents(groups.expenses),
                netProfit: try Self.cents(try Self.sum(groups.income, groups.expenses.negated())),
                imbalance: try Self.cents(groups.imbalance), incomeFrom: Day(yearStart) ?? when.dayOf(now)),
            accounts: try accounts.map { account, path in
                let kind = Kind(account.accountType)
                let unit = foreign[account.guid]
                return Overview.Account(
                    id: account.guid,
                    parentId: accounts.contains { $0.account.guid == account.parentGuid } ? account.parentGuid : nil,
                    name: account.name, path: path, type: account.accountType, currency: unit?.code ?? currency,
                    balance: try Self.text(own[account.guid] ?? .zero, in: unit),
                    total: try Self.text(totals[account.guid] ?? .zero, in: unit),
                    creditNormal: kind.isCreditNormal, placeholder: account.placeholder, hidden: account.hidden,
                    bankLinked: links[account.guid] != nil,
                    bankUpdatedAt: try links[account.guid]?.checkedAt.map(instant),
                    bankUpdatedBy: links[account.guid]?.checkedAt.map { _ in .simplefin },
                    reconciledOn: reconciled[account.guid].flatMap(Day.init),
                    latestTransactionOn: latest[account.guid].flatMap(Day.init),
                    waitingSince: links[account.guid].flatMap { bank.waitingSince($0.id) }.flatMap(Day.init),
                    isShares: unit?.isCurrency == false ? true : nil, color: colors[account.guid], limit: places[account.guid])
            },
            bank: .init(
                links: bank.links.count, pending: bank.pending(),
                lastSyncedAt: try bank.links.compactMap(\.checkedAt).max().map(instant)),
            freshness: .init(
                bankUpdatedAt: try bank.links.compactMap(\.checkedAt).max().map(instant),
                bankUpdatedBy: bank.links.contains { $0.checkedAt != nil } ? .simplefin : nil,
                reconciledOn: reconciled.values.max().flatMap(Day.init),
                latestTransactionOn: latest.values.max().flatMap(Day.init),
                waitingSince: bank.links.compactMap { bank.waitingSince($0.id) }.min().flatMap(Day.init),
                changedAt: try books.changedAt(id).map(instant)))
    }

    /// The main groups, the way people read them.
    private struct Groups {
        var assets = Money.zero, liabilities = Money.zero, equity = Money.zero
        var income = Money.zero, expenses = Money.zero, imbalance = Money.zero

        mutating func add(_ balance: Money, _ thisYear: Money, kind: Kind, name: String) throws {
            if LocalBook.isUnplaced(name) { return imbalance = try LocalBook.sum(imbalance, balance) }
            switch kind {
            case .asset: assets = try LocalBook.sum(assets, balance)
            case .liability: liabilities = try LocalBook.sum(liabilities, balance.negated())
            case .equity: equity = try LocalBook.sum(equity, balance.negated())
            case .income: income = try LocalBook.sum(income, thisYear.negated())
            case .expense: expenses = try LocalBook.sum(expenses, thisYear)
            case .other: break
            }
        }
    }

    enum Kind {
        case asset, liability, equity, income, expense, other

        init(_ type: String) {
            self = switch type {
            case "ASSET", "BANK", "CASH", "CHECKING", "SAVINGS", "MONEYMRKT", "RECEIVABLE", "STOCK", "MUTUAL", "CURRENCY":
                .asset
            case "LIABILITY", "CREDIT", "CREDITLINE", "PAYABLE": .liability
            case "EQUITY": .equity
            case "INCOME": .income
            case "EXPENSE": .expense
            default: .other
            }
        }

        var isCreditNormal: Bool { self == .liability || self == .equity || self == .income }
    }

    /// "Imbalance-USD" and "Orphan-USD": where GnuCash puts what nobody placed.
    static func isUnplaced(_ name: String) -> Bool {
        let parts = name.trimmingCharacters(in: .whitespaces).lowercased()
            .split(separator: "-", omittingEmptySubsequences: false)
        guard let word = parts.first, word == "imbalance" || word == "orphan" else { return false }
        return parts.count == 1 || (parts.count == 2 && parts[1].count == 3 && parts[1].allSatisfy(\.isLetter))
    }

    static func flat(
        _ accounts: [SaldimaBook.Account], under path: String = ""
    ) -> [(account: SaldimaBook.Account, path: String)] {
        accounts.flatMap { account in
            let own = path.isEmpty ? account.name : "\(path):\(account.name)"
            return [(account, own)] + flat(account.children, under: own)
        }
    }

    // MARK: One account

    private func activity(_ call: GetAccountActivity) async throws -> AccountActivity {
        let store = try opened().store
        guard let account = try await store.account(call.accountId), account.accountType != "ROOT" else {
            throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
        }
        let foreign = try await store.foreignAccounts()[account.guid]
        let currency = try await currency(of: store)
        struct Entry {
            let transaction: StoredTransaction, split: StoredSplit, id: Guid, amount: Money

            var key: (String, Guid, Guid) { (transaction.date, transaction.guid, id) }
            var cursor: String { "\(transaction.date).\(transaction.guid).\(id)" }
        }
        let after = call.cursor.flatMap { cursor -> (String, Guid, Guid)? in
            let parts = cursor.split(separator: ".").map(String.init)
            guard parts.count == 3, let transaction = Guid(parts[1]), let split = Guid(parts[2]) else { return nil }
            return (parts[0], transaction, split)
        }
        var members: Set<Guid> = [account.guid], names: [Guid: String] = [:]
        if call.choices?.inside == true {
            let units = try await store.foreignAccounts(), whole = Self.flat(try await store.accounts()).first { $0.account.guid == account.guid }?.account
            let inside = Self.flat(whole?.children ?? []).map(\.account)
            guard foreign?.isCurrency != false, inside.allSatisfy({ units[$0.guid]?.code == foreign?.code }) else {
                throw Self.invalid(say("The accounts inside are not all in the same currency."))
            }
            members.formUnion(inside.map(\.guid))
            names = Dictionary(uniqueKeysWithValues: inside.map { ($0.guid, $0.name) })
        }
        let units = members.count > 1 ? try await store.foreignAccounts() : [:]
        let entries = try await store.transactions().flatMap { transaction in
            transaction.splits.compactMap { split -> Entry? in
                guard members.contains(split.accountGuid) else { return nil }
                let id = split.guid ?? transaction.guid
                return Entry(
                    transaction: transaction, split: split, id: id, amount: (units[split.accountGuid] ?? foreign).map { $0.amounts[id] ?? .zero } ?? split.value)
            }
        }
        .sorted { $0.key > $1.key }
        let balance = try entries.reduce(Money.zero) { try Self.sum($0, $1.amount) }

        let limit = max(1, call.limit ?? 50)
        if let choices = call.choices, choices != .init() {
            var left = balance, known: [(entry: Entry, after: Money)] = []
            for entry in entries {
                known.append((entry, left))
                left = try Self.sum(left, entry.amount.negated())
            }
            let finding = Finding(
                from: choices.from?.rawValue, to: choices.to?.rawValue, least: try choices.least.map { try Money.parseExact($0.rawValue) },
                most: try choices.most.map { try Money.parseExact($0.rawValue) }, states: choices.state.map { [$0] })
            let worded = choices.words.isEmpty ? nil : Set(try await store.find(Finding(words: choices.words, accounts: members), limit: .max).map(\.transaction.guid))
            known = known.filter { one in
                let day = one.entry.transaction.date.prefix(10)
                return finding.fits(one.entry.split) && worded?.contains(one.entry.transaction.guid) != false && finding.from.map { day >= $0 } != false && finding.to.map { day <= $0 } != false
            }
            switch choices.order {
            case .newest: break
            case .oldest: known.reverse()
            case .largest:
                func size(_ money: Money) -> Money { money.num < 0 ? money.negated() : money }
                known = known.enumerated().sorted { one, other in
                    let difference = (try? Money.subtract(size(one.element.entry.amount), size(other.element.entry.amount)))?.num ?? 0
                    return difference == 0 ? one.offset < other.offset : difference > 0
                }.map(\.element)
            case .description:
                known = known.enumerated().sorted { one, other in
                    let found = one.element.entry.transaction.description.localizedCaseInsensitiveCompare(other.element.entry.transaction.description)
                    return found == .orderedSame ? one.offset < other.offset : found == .orderedAscending
                }.map(\.element)
            }
            let start = min(call.cursor.flatMap { Int($0) } ?? 0, known.count), page = known[start...].prefix(limit)
            var rows: [AccountActivity.Entry] = []
            for one in page { if let row = try await row(one.entry.transaction, one.entry.split, one.entry.id, one.entry.amount, one.after, foreign, store, in: names[one.entry.split.accountGuid]) { rows.append(row) } }
            return AccountActivity(
                accountId: account.guid, currency: foreign?.code ?? currency, balance: try Self.text(balance, in: foreign), creditNormal: Kind(account.accountType).isCreditNormal,
                entries: rows, nextCursor: start + page.count < known.count ? String(start + page.count) : nil)
        }
        let start = after.map { after in entries.firstIndex { $0.key < after } ?? entries.count } ?? 0
        let page = entries[start...].prefix(limit)
        var running = try entries[start...].reduce(Money.zero) { try Self.sum($0, $1.amount) }
        var rows: [AccountActivity.Entry] = []
        for entry in page {
            if let row = try await row(entry.transaction, entry.split, entry.id, entry.amount, running, foreign, store) { rows.append(row) } else { continue }
            running = try Self.sum(running, entry.amount.negated())
        }
        return AccountActivity(
            accountId: account.guid, currency: foreign?.code ?? currency, balance: try Self.text(balance, in: foreign),
            creditNormal: Kind(account.accountType).isCreditNormal, entries: rows,
            nextCursor: start + page.count < entries.count ? page.last?.cursor : nil,
            // Only with the first page.
            balances: call.cursor == nil ? try balances(entries.map { ($0.transaction.date, $0.split.reconcileState, $0.amount) }, in: foreign) : nil)
    }

    private func row(
        _ transaction: StoredTransaction, _ split: StoredSplit, _ id: Guid, _ amount: Money, _ after: Money, _ foreign: ForeignAccount?, _ store: BookStore, in place: String? = nil
    ) async throws -> AccountActivity.Entry? {
        let others = transaction.splits.filter { $0.guid != split.guid }
        var counter: AccountActivity.CounterAccount?
        if transaction.splits.count == 2, let other = others.first?.accountGuid, let name = try await store.account(other)?.name { counter = .init(id: other, name: name) }
        guard let day = Day(String(transaction.date.prefix(10))) else { return nil }
        var row = AccountActivity.Entry(
            transactionId: transaction.guid, splitId: id, date: day, description: transaction.description, amount: try Self.text(amount, in: foreign),
            runningBalance: try Self.text(after, in: foreign), reconcileState: Self.state(split), counterAccount: counter, hasReceipt: Self.hasReceipt(transaction), voided: transaction.voided)
        row.inside = place
        return row
    }

    /// The newest first.
    private func balances(_ entries: [(day: String, state: String, amount: Money)], in foreign: ForeignAccount?) throws -> AccountActivity.Balances {
        let today = when.dayOf(clock.now()).rawValue
        func sum(_ wanted: (String, String) -> Bool) throws -> Money {
            try entries.reduce(.zero) { wanted($1.day, $1.state) ? try Self.sum($0, $1.amount) : $0 }
        }
        let later = try sum { _, _ in true }
        var running = later, lowest = later
        for entry in entries {
            // What it is on each day from now on, and today.
            guard entry.day.prefix(10) > today else { break }
            running = try Self.sum(running, entry.amount.negated())
            if try Self.sum(running, lowest.negated()).num < 0 { lowest = running }
        }
        func text(_ money: Money) throws -> Amount { try Self.text(money, in: foreign) }
        return .init(
            today: try text(running), later: try text(later), cleared: try text(sum { $1 == "c" || $1 == "y" }),
            reconciled: try text(sum { $1 == "y" }), lowest: try text(lowest))
    }

    // MARK: Transactions

    private func transaction(_ id: Guid) async throws -> GetTransaction.Reply {
        let store = try opened().store
        let found = try await stored(id, in: store)
        let paths = try await paths(in: store)
        let (number, notes) = try await store.numberAndNotes(of: id)
        guard let day = Day(String(found.date.prefix(10))) else { throw ClientError.badReply }
        let isLocked = if try await store.readOnlyReason(of: id) != nil { true } else { try await isLong(ago: found.date, in: store) }
        let own = try await currency(of: store), code = try await store.currency(of: id) ?? own, foreign = try await store.foreignAccounts()
        return .init(transaction: BookTransaction(
            guid: id, date: day, description: found.description, num: number, notes: notes,
            currency: code, docLink: found.docLink, simplefinId: found.simplefinId,
            voided: found.voided, isLocked: isLocked,
            splits: try found.splits.map { split in
                let there = foreign[split.accountGuid], unit = there?.code ?? own, isSame = unit == code && there?.isCurrency != false
                return .init(
                    splitId: split.guid ?? id, accountGuid: split.accountGuid,
                    accountPath: paths[split.accountGuid] ?? "", memo: split.memo,
                    amount: try Self.cents(split.value), quantity: isSame ? nil : try Self.text(split.quantity ?? split.value, in: there),
                    unit: isSame ? nil : unit, reconcileState: Self.state(split))
            }, reversal: try await store.reversal(of: id).flatMap { other in Day(String(other.date.prefix(10))).map { .init(id: other.guid, date: $0) } },
            paper: try await paper(of: found, in: store)))
    }

    /// Only what is in a lot can belong to an invoice.
    private func paper(of found: StoredTransaction, in store: BookStore) async throws -> BookTransaction.Paper? {
        guard !found.lots.isEmpty else { return nil }
        let all = try await store.documents()
        guard let one = all.first(where: { $0.transaction == found.guid || $0.payments.contains { $0.id == found.guid } }) else { return nil }
        // A part that was paid stands for the whole.
        let whole = all.first { BookStore.isPart(one, of: $0) } ?? one
        return .init(id: whole.id, kind: whole.kind, number: whole.number, isCreditNote: whole.isCreditNote)
    }

    private func search(_ call: SearchTransactions) async throws -> SearchTransactions.Reply {
        let store = try opened().store, all = Self.flat(try await store.accounts())
        let paths = Dictionary(uniqueKeysWithValues: all.map { ($0.account.guid, $0.path) }), own = try await currency(of: store)
        var accounts: Set<Guid>?
        if let id = call.accountId {
            guard let account = all.first(where: { $0.account.guid == id })?.account else { return .init(transactions: []) }
            accounts = call.includeSubaccounts == true ? Set([id] + Self.flat(account.children).map(\.account.guid)) : [id]
        }
        let finding = Finding(
            words: call.query ?? "", accounts: accounts, from: call.from?.rawValue, to: call.to?.rawValue,
            least: try call.minAmount.map { try Money.parseExact($0.rawValue) }, most: try call.maxAmount.map { try Money.parseExact($0.rawValue) },
            states: call.reconcileState.map { [$0] }, isLinked: call.hasDocLink == true)
        return .init(transactions: try await store.find(finding, limit: max(1, call.limit ?? 50)).compactMap { found in
            let transaction = found.transaction
            guard let day = Day(String(transaction.date.prefix(10))) else { return nil }
            return .init(
                guid: transaction.guid, date: day, description: transaction.description, num: found.number, notes: found.notes,
                currency: found.currency ?? own, docLink: transaction.docLink, voided: transaction.voided,
                splits: try transaction.splits.map { split in
                    .init(
                        accountGuid: split.accountGuid, accountPath: paths[split.accountGuid] ?? "", memo: split.memo,
                        amount: try Self.cents(split.value), reconcileState: Self.state(split), splitId: split.guid)
                })
        })
    }

    func stored(_ id: Guid, in store: BookStore) async throws -> StoredTransaction {
        guard let found = try await store.transactions().first(where: { $0.guid == id }) else {
            throw ToolFailure(code: .notFound, message: say("That transaction is no longer in your book."), retryable: false)
        }
        return found
    }

    private func paths(in store: BookStore) async throws -> [Guid: String] {
        Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.path) })
    }

    // MARK: Receipts

    private func receipt(of id: Guid) async throws -> (any Sendable, [ToolImage]) {
        let (book, store) = try opened()
        let path = try await stored(id, in: store).docLink ?? ""
        guard let photo = books.receipt(path, of: book) else {
            throw ToolFailure(
                code: .notFound, message: say("The photo of this receipt is not on this iPhone."), retryable: false)
        }
        let type = photo.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
        return (
            GetReceipt.Reply(transactionId: id, mimeType: type, sizeBytes: photo.count),
            [ToolImage(data: photo, mimeType: type)])
    }

    private func createReceipt(_ call: CreateReceipt) async throws -> CreateReceipt.Reply {
        let (book, store) = try opened()
        let amount = try Money.parse(call.amount.rawValue, in: await currency(of: store))
        guard amount.num > 0 else { throw Self.invalid(say("The amount must be more than zero.")) }
        let description = call.description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else { throw Self.invalid(say("Add a shop name or description.")) }
        guard call.expenseAccountId != call.paymentAccountId else { throw Self.invalid(say("Choose two different accounts.")) }
        for id in [call.expenseAccountId, call.paymentAccountId] {
            guard let account = try await store.account(id), account.accountType != "ROOT" else {
                throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
            }
            guard !account.placeholder else {
                throw Self.invalid(say("\"\(account.name)\" only groups other accounts. Choose one inside it."))
            }
        }
        try await checkIsOpen(call.date.rawValue, in: store)
        let transactions = try await store.transactions()
        if call.dryRun == true {
            let paid = amount.negated().normalized()
            let matches = transactions.compactMap { transaction -> (Int, CreateReceipt.Reply.PossibleMatch)? in
                guard !transaction.voided, let day = Day(String(transaction.date.prefix(10))) else { return nil }
                let apart = day.days(to: call.date)
                guard apart <= Self.receiptWindowDays, let shown = try? Self.cents(paid),
                      transaction.splits.contains(where: {
                          $0.accountGuid == call.paymentAccountId && $0.value.normalized() == paid
                      })
                else { return nil }
                return (apart, .init(
                    transactionId: transaction.guid, date: day, description: transaction.description, amount: shown,
                    hasReceipt: Self.hasReceipt(transaction)))
            }
            return .init(possibleMatches: matches.sorted { $0.0 < $1.0 }.map(\.1), dryRun: true)
        }
        guard let image = call.image else { throw Self.invalid(say("Add a photo of the receipt.")) }
        // The photo's name comes from the key, so a second try finds the first.
        let path = path(for: call.idempotencyKey, image)
        if let done = transactions.first(where: { $0.docLink == path }) {
            return .init(transactionId: done.guid, possibleMatches: [], dryRun: false)
        }
        let id = try await saving {
            try books.saveReceipt(Self.bytes(of: image), at: path, of: book)
            return try await store.post(
                date: call.date.rawValue, description: description,
                splits: [
                    StoredSplit(accountGuid: call.expenseAccountId, value: amount),
                    StoredSplit(accountGuid: call.paymentAccountId, value: amount.negated()),
                ],
                receiptPath: path, ids: ids)
        }
        return .init(transactionId: id, possibleMatches: [], dryRun: false)
    }

    private func attachReceipt(_ call: AttachReceipt) async throws -> AttachReceipt.Reply {
        let (book, store) = try opened()
        let found = try await stored(call.transactionId, in: store)
        let path = path(for: call.idempotencyKey, call.image)
        if found.docLink == path { return .init(transactionId: found.guid, replaced: false) }
        let hasLink = found.docLink?.isEmpty == false
        guard !hasLink || call.replace == true else {
            throw ToolFailure(code: .conflict, message: say("That transaction already has a receipt."), retryable: false)
        }
        try await saving {
            try books.saveReceipt(Self.bytes(of: call.image), at: path, of: book)
            try await store.attachReceipt(path, to: found.guid)
        }
        return .init(transactionId: found.guid, replaced: hasLink)
    }

    /// After a save that failed, what is in memory is ahead of the disk. So it is
    /// let go of, and the next question reads the file again.
    func saving<Value: Sendable>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch {
            current = nil
            throw ToolFailure(
                code: .internal, message: say("That could not be saved on this iPhone. Is there enough space?"), retryable: true)
        }
    }

    private func path(for key: String, _ image: ReceiptImage) -> String {
        let hex = Guid(key)?.rawValue ?? ids.guid().rawValue
        var name = "", rest = Substring(hex)
        for length in [8, 4, 4, 4, 12] {
            name += (name.isEmpty ? "" : "-") + rest.prefix(length)
            rest = rest.dropFirst(length)
        }
        return "receipts/\(name).\(image.mimeType == .png ? "png" : "jpg")"
    }

    private static func bytes(of image: ReceiptImage) throws -> Data {
        guard let bytes = Data(base64Encoded: image.dataBase64) else { throw ClientError.badReply }
        return bytes
    }

    // MARK: Small things

    static func invalid(_ message: String) -> ToolFailure {
        ToolFailure(code: .invalidArgument, message: message, retryable: false)
    }

    private static func hasReceipt(_ transaction: StoredTransaction) -> Bool {
        PhoneBooks.isReceiptPath(transaction.docLink ?? "")
    }

    private static func state(_ split: StoredSplit) -> AccountActivity.ReconcileState {
        AccountActivity.ReconcileState(rawValue: split.reconcileState) ?? .unknown
    }

    func instant(_ date: Date) throws -> Instant {
        guard let instant = Instant(date.formatted(.iso8601)) else { throw ClientError.badReply }
        return instant
    }

    static func sum(_ left: Money, _ right: Money) throws -> Money { try Money.add(left, right) }

    static func cents(_ value: Money) throws -> Amount {
        guard let amount = Amount(try value.written()) else { throw ClientError.badReply }
        return amount
    }

    /// Shares need more places than money does.
    static func text(_ value: Money, in foreign: ForeignAccount?) throws -> Amount {
        guard foreign?.isCurrency == false else { return try cents(value) }
        // Shares can have many digits, and none of them may get lost.
        let isShort = (try? value.rounded(toFraction: 10_000))?.normalized() == value.normalized()
        return try decimal(value, isShort ? 10_000 : 1_000_000)
    }

    static func decimal(_ value: Money, _ fraction: Int64) throws -> Amount {
        guard let amount = Amount(try value.formatted(fraction: fraction)) else { throw ClientError.badReply }
        return amount
    }
}
