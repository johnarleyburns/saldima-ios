// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Banks: asking them, and deciding what each of their transactions is.
extension LocalBook {
    private static let day = 86_400
    /// Banks update once a day, and SimpleFIN allows 24 requests in one.
    private static let pause: TimeInterval = 15 * 60
    /// The most one request may cover, and the least it is worth asking for.
    private static let widest = 90, narrowest = 7
    private static let mostRequests = 20

    // MARK: The list

    func record(of book: String) throws -> BankRecord {
        do {
            return try BankRecord.load(from: books, book)
        } catch {
            throw ToolFailure(
                code: .internal, message: say("The list of linked banks could not be read. Your book is fine."),
                retryable: true)
        }
    }

    /// Reads, changes and writes without a pause, so nothing can come in between.
    @discardableResult
    func change<Value>(_ book: String, _ change: (inout BankRecord) throws -> Value) throws -> Value {
        var record = try record(of: book)
        let before = record
        let value = try change(&record)
        if record != before { try record.save(to: books, book) }
        return value
    }

    func listBankLinks() async throws -> ListBankLinks.Reply {
        let (book, store) = try opened()
        let names = Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account.name) })
        let record = try record(of: book)
        return .init(links: try record.links.map { link in
            .init(
                id: link.id, bankAccountName: link.name, accountId: link.account,
                accountName: names[link.account] ?? say("(deleted account)"),
                lastSyncedAt: try link.checkedAt.map(instant), historySince: try link.since.map(instant),
                pending: record.pending(link.id))
        })
    }

    // MARK: Connecting

    /// Accounts that a person can post to.
    func postable(in store: BookStore) async throws -> [(account: SaldimaBook.Account, path: String)] {
        let foreign = try await store.foreignAccounts()
        return Self.flat(try await store.accounts()).filter {
            !$0.account.placeholder && !$0.account.hidden && foreign[$0.account.guid]?.isCurrency != false
        }
    }

    func claim(_ token: String) async throws -> ClaimSimplefinToken.Reply {
        let (book, store) = try opened()
        let eligible = try await postable(in: store).filter { Self.linkable.contains($0.account.accountType) }
        let feed = SimplefinFeed(transport: transport)
        let connection: Guid, address: String
        // The token works once. If only the list of accounts was lost, the same
        // token picks up where it stopped.
        if let claimed, claimed.token == token, claimed.book == book,
           let kept = try? await keys.address(for: claimed.connection) {
            (connection, address) = (claimed.connection, kept)
        } else {
            do {
                address = try await feed.claim(token)
            } catch SimplefinFeed.Trouble.unreachable {
                throw Self.silent(Self.whose(token))
            } catch let error as SimplefinFeed.Trouble {
                throw ToolFailure(
                    code: .bankTokenUsed,
                    message: error == .unpaid
                        ? say("\(Self.whose(token)) says that a payment is due. Sign in there to see it.")
                        : say("That setup token was already used or isn't valid. Please get a new one."),
                    retryable: false)
            }
            connection = ids.guid()
            do {
                try await keys.keep(address, for: connection)
            } catch {
                throw ToolFailure(
                    code: .internal, message: say("This iPhone could not keep the connection safely. Does it have a passcode?"),
                    retryable: false)
            }
            claimed = (token, book, connection)
        }
        let accounts: [SimplefinFeed.Account]
        do {
            accounts = try await feed.accounts(at: address).accounts
        } catch is SimplefinFeed.Trouble {
            throw Self.silent(BankService.name(of: address))
        }
        return try await remember(connection, accounts.map { ($0.id, $0.name) }, in: book, eligible: eligible)
    }

    /// Keeps the list of accounts behind a new connection, for the person to choose from.
    func remember(
        _ connection: Guid, _ accounts: [(id: String, name: String)], in book: String, eligible: [(account: SaldimaBook.Account, path: String)]
    ) async throws -> ClaimSimplefinToken.Reply {
        let (linked, unused) = try change(book) { record in
            record.connections.removeAll { $0.id == connection }
            record.connections.append(.init(id: connection, accounts: Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { $1 })))
            return (Set(record.links.map(\.bankAccount)), record.dropUnused(except: connection))
        }
        for old in unused { try? await keys.forget(old) }
        return .init(
            connectionId: connection,
            bankAccounts: accounts.map { .init(simplefinAccountId: $0.id, name: $0.name, linked: linked.contains($0.id)) },
            eligibleAccounts: eligible.map { .init(accountId: $0.account.guid, path: $0.path) })
    }

    /// What has statements of a bank. A payment is negative in both.
    static let linkable: Set<String> = ["BANK", "CREDIT"]

    private static func silent(_ service: String) -> ToolFailure {
        ToolFailure(code: .bankUnreachable, message: say("\(service) didn't answer. Try again shortly."), retryable: true)
    }

    private static func whose(_ token: String) -> String {
        BankService.name(of: Data(base64Encoded: token).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    /// An account for a bank that the book does not have yet, beside the others of
    /// its kind.
    func addBankAccount(_ call: AddBankAccount) async throws -> AddBankAccount.Reply {
        let store = try opened().store
        let name = String(call.name.replacing(":", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard !name.isEmpty else { throw Self.invalid(say("Give the account a name.")) }
        let all = Self.flat(try await store.accounts()).map(\.account)
        let type = call.isCard ? "CREDIT" : "BANK"
        let sister = all.first { $0.accountType == type && !Self.isUnplaced($0.name) && $0.parentGuid != nil }
        let top = all.first { $0.accountType == (call.isCard ? "LIABILITY" : "ASSET") }
        let parent = sister?.parentGuid ?? top?.guid
        let taken = Set(all.filter { $0.parentGuid == parent }.map(\.name))
        let free = taken.contains(name) ? (2...99).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) } ?? name : name
        let id = try await saving {
            try await store.createAccount(
                .init(name: free, type: call.isCard ? .credit : .bank, parentGuid: parent), ids: ids)
        }
        return .init(accountId: id)
    }

    func createLink(_ call: CreateBankLink) async throws -> CreateBankLink.Reply {
        let (book, store) = try opened()
        guard try await postable(in: store).contains(where: {
            $0.account.guid == call.accountId && Self.linkable.contains($0.account.accountType)
        }) else { throw Self.invalid(say("Choose a bank account or card in your book to link to.")) }
        let id = ids.guid()
        return try change(book) { record in
            // The name is the bank's own, never the caller's.
            guard let name = record.connections.first(where: { $0.id == call.connectionId })?
                .accounts[call.simplefinAccountId]
            else {
                throw ToolFailure(
                    code: .notFound, message: say("That bank connection is no longer here."), retryable: false)
            }
            if let there = record.links.first(where: { $0.bankAccount == call.simplefinAccountId }) {
                if there.account == call.accountId, there.connection == call.connectionId { return .init(linkId: there.id) }
                throw ToolFailure(code: .conflict, message: say("\"\(name)\" is already linked."), retryable: false)
            }
            record.links.append(.init(
                id: id, connection: call.connectionId, bankAccount: call.simplefinAccountId, name: name,
                account: call.accountId))
            return .init(linkId: id)
        }
    }

    func deleteLink(_ id: Guid) async throws -> DeleteBankLink.Reply {
        let book = try opened().id
        let (discarded, unused) = try change(book) { record in
            guard record.links.contains(where: { $0.id == id }) else { throw Self.notLinked }
            let waiting = record.pending(id)
            record.links.removeAll { $0.id == id }
            record.rows.removeAll { $0.link == id }
            return (waiting, record.dropUnused())
        }
        for connection in unused { try? await keys.forget(connection) }
        return .init(deleted: true, discardedPending: discarded)
    }

    private static let notLinked = ToolFailure(
        code: .notFound, message: say("That bank account is no longer linked."), retryable: false)

    // MARK: Asking the banks

    /// One after another. A bank that fails never stops the others.
    func sync(_ wanted: [Guid]?) async throws -> SyncBankLinks.Reply {
        let (book, store) = try opened()
        let links = try record(of: book).links
        if let wanted, wanted.contains(where: { id in !links.contains { $0.id == id } }) { throw Self.notLinked }
        let now = clock.now()
        let transactions = try await store.transactions()
        let accounts = Set(try await postable(in: store).map(\.account.guid))
        // Accounts at one bank come in one answer, so it is asked for only once.
        var answers: [String: Result<SimplefinFeed.Reply, SimplefinFeed.Trouble>] = [:]
        var results: [SyncBankLinks.Reply.Result] = []
        // A German bank is visited once for all of its accounts, because each visit may have to be confirmed.
        var visits: [Guid: Result<GermanVisit, GermanTrouble>] = [:]
        for link in links where wanted?.contains(link.id) != false {
            if let checked = link.checkedAt, (0..<Self.pause).contains(now.timeIntervalSince(checked)) {
                results.append(.init(linkId: link.id, status: .skippedRecent, new: 0))
                continue
            }
            guard accounts.contains(link.account) else {
                results.append(.init(
                    linkId: link.id, status: .failed, new: 0,
                    message: say("The account it was linked to is gone. Remove this bank and connect it again.")))
                continue
            }
            if let address = try? await keys.address(for: link.connection), let kept = GermanBank(address) {
                results.append(await fetch(link, from: kept, of: book, start: Self.start(for: link, transactions, now: now), now: now, &visits))
                continue
            }
            do {
                let new = try await fetch(link, of: book, from: Self.start(for: link, transactions, now: now), now: now, &answers)
                results.append(.init(linkId: link.id, status: .synced, new: new))
            } catch let trouble as SimplefinFeed.Trouble {
                results.append(.init(linkId: link.id, status: .failed, new: 0, message: Self.words(for: trouble, await service(of: link))))
            }
        }
        for case .success(let visit) in visits.values { await visit.dialog.end() }
        // Not one answer: that is the phone's connection, not the banks'.
        if !answers.isEmpty, answers.values.allSatisfy({ if case .failure(.unreachable) = $0 { true } else { false } }) {
            throw ClientError.unreachable
        }
        return .init(results: results, pending: try record(of: book).pending())
    }

    /// The first look goes back a year for an empty account. One that is already
    /// kept needs only what is new, with 90 days to be sure.
    static func start(for link: BankRecord.Link, _ transactions: [StoredTransaction], now: Date) -> Int {
        let now = end(at: now)
        if let found = link.foundAt { return max(0, Int(found.timeIntervalSince1970) - day) }
        let year = now - 365 * day
        let newest = transactions.lazy
            .filter { $0.splits.contains { $0.accountGuid == link.account } }
            .map { String($0.date.prefix(10)) }.max()
        guard let newest, let date = try? Date(newest, strategy: .iso8601.year().month().day()) else { return year }
        return max(year, min(now - 90 * day, Int(date.timeIntervalSince1970) - 7 * day))
    }

    /// The end is not included in what a bank answers, so it is a second later.
    /// Counting back from here too makes 90 days one request, not two.
    private static func end(at now: Date) -> Int { Int(now.timeIntervalSince1970) + 1 }

    /// Goes back in steps, because banks answer for 90 days at most. Each step is
    /// kept at once, so a later one that fails loses nothing.
    private func fetch(
        _ link: BankRecord.Link, of book: String, from start: Int, now: Date,
        _ answers: inout [String: Result<SimplefinFeed.Reply, SimplefinFeed.Trouble>]
    ) async throws -> Int {
        guard let address = try? await keys.address(for: link.connection) else { throw SimplefinFeed.Trouble.refused }
        let feed = SimplefinFeed(transport: transport)
        var end = Self.end(at: now)
        var width = Self.widest, requests = 0, new = 0, found = false, landed = false
        while end > start, requests < Self.mostRequests {
            requests += 1
            let from = max(start, end - width * Self.day)
            let key = "\(link.connection).\(from).\(end)"
            let answer: Result<SimplefinFeed.Reply, SimplefinFeed.Trouble>
            if let known = answers[key] {
                answer = known
            } else {
                do {
                    answer = .success(try await feed.accounts(at: address, from: from, to: end))
                } catch let trouble as SimplefinFeed.Trouble {
                    answer = .failure(trouble)
                }
                answers[key] = answer
            }
            let rows: [BankRecord.Row], reply: SimplefinFeed.Reply
            do {
                reply = try answer.get()
                guard let account = reply.accounts.first(where: { $0.id == link.bankAccount }) else {
                    throw SimplefinFeed.Trouble.refused
                }
                rows = try self.rows(account.transactions ?? [], for: link)
            } catch {
                if landed { break }
                throw error
            }
            // A bank may answer for fewer days than asked, and says so.
            let capped = reply.notes.filter { $0.account == nil || $0.account == link.bankAccount }
                .compactMap(\.days).first { $0 < width }
            let reached = capped.map { max(start, end - $0 * Self.day) } ?? from
            if let capped { width = max(Self.narrowest, capped) }
            let isFirst = !landed
            new += try change(book) { record in
                guard let index = record.links.firstIndex(where: { $0.id == link.id }) else { return 0 }
                let since = Date(timeIntervalSince1970: TimeInterval(reached))
                record.links[index].since = min(record.links[index].since ?? since, since)
                if isFirst { record.links[index].checkedAt = now }
                return record.add(rows)
            }
            landed = true
            if !rows.isEmpty { found = true }
            end = reached
        }
        // Only when something came. A bank that sends nothing at first would
        // otherwise never be asked for the past again.
        if found {
            try change(book) { record in
                guard let index = record.links.firstIndex(where: { $0.id == link.id }) else { return }
                record.links[index].foundAt = now
            }
        }
        // What is in the book already carries the bank's own id.
        let before = try record(of: book).pending(link.id)
        try await settle(book)
        return max(0, new - (before - (try record(of: book).pending(link.id))))
    }

    private func rows(_ transactions: [SimplefinFeed.Transaction], for link: BankRecord.Link) throws -> [BankRecord.Row] {
        var alike: [String: Int] = [:]
        // Zero means that the bank has not posted it yet. It comes back when it is.
        return try transactions.filter { $0.posted > 0 }.map { transaction in
            guard let value = try? Money.parseHalfUp(transaction.amount, fraction: 1_000),
                  let amount = try? value.written(), transaction.posted < 1e11
            else { throw SimplefinFeed.Trouble.unreadable }
            let date = Date(timeIntervalSince1970: transaction.posted).formatted(.iso8601.year().month().day())
            var bankId = transaction.id
            if bankId.isEmpty {
                // Two coffees on one day are two purchases.
                let contents = "noid:\(date):\(amount):\(transaction.description)"
                alike[contents, default: 0] += 1
                bankId = "\(contents)#\(alike[contents, default: 1])"
            }
            return .init(
                id: ids.guid(), link: link.id, bankId: bankId, date: date, amount: amount,
                payee: transaction.description, status: .pending)
        }
    }

    private func service(of link: BankRecord.Link) async -> String {
        BankService.name(of: (try? await keys.address(for: link.connection)) ?? "")
    }

    private static func words(for trouble: SimplefinFeed.Trouble, _ service: String) -> String {
        switch trouble {
        case .unreachable: say("\(service) didn't answer. Try again shortly.")
        case .unpaid: say("\(service) says that a payment is due. Sign in there to see it.")
        case .unreadable: say("The bank sent something that could not be read. Try again later.")
        case .badToken, .refused: say("This connection has ended. Remove this bank and connect it again.")
        }
    }

    // MARK: Review

    /// By account, the bank ids that its transactions carry.
    private func recorded(in store: BookStore) async throws -> [Guid: [String: Guid]] {
        var found: [Guid: [String: Guid]] = [:]
        for transaction in try await store.transactions() {
            guard let id = transaction.simplefinId else { continue }
            for split in transaction.splits { found[split.accountGuid, default: [:]][id] = transaction.guid }
        }
        return found
    }

    func settle(_ book: String) async throws {
        let opened = try opened()
        guard opened.id == book else { return }
        let recorded = try await recorded(in: opened.store)
        try change(book) { $0.settle(with: recorded) }
    }

    func listPending(_ call: ListPendingBankTransactions) async throws -> ListPendingBankTransactions.Reply {
        let (book, store) = try opened()
        try await settle(book)
        let record = try record(of: book)
        if let link = call.linkId, record.account(of: link) == nil { throw Self.notLinked }
        let status: BankRecord.Status = call.status == .skipped ? .skipped : .pending
        let rows = record.rows
            .filter { $0.status == status && (call.linkId == nil || $0.link == call.linkId) && record.account(of: $0.link) != nil }
            .sorted { $0.cursor > $1.cursor }
        let start = call.cursor.map { cursor in rows.firstIndex { $0.cursor < cursor } ?? rows.count } ?? 0
        let page = rows[start...].prefix(max(1, call.limit ?? 50))

        let postable = Set(try await postable(in: store).map(\.account.guid))
        let transactions = try await store.transactions()
        let waiting = page.isEmpty ? [] : try await waiting(in: store), foreign = try await store.foreignAccounts(), own = try await currency(of: store)
        let amounts = Set(try page.map { try Money.parseExact($0.amount).normalized() })
        var hints: [String: Hints] = [:]
        let items = try page.compactMap { row -> PendingBankTransaction? in
            guard let account = record.account(of: row.link), let day = Day(row.date), let amount = Amount(row.amount)
            else { return nil }
            let isFromFile = row.batch != nil, key = "\(account) \(isFromFile)"
            let hint = hints[key] ?? Hints(
                transactions, account: account, amounts: amounts, taken: isFromFile ? Self.taken(by: row.link, record) : nil)
            hints[key] = hint
            let guess = hint.history.account(for: row.payee).flatMap { $0 != account && postable.contains($0) ? $0 : nil }
            let value = try Money.parseExact(row.amount)
            return .init(
                id: row.id, linkId: row.link, accountId: account, date: day, amount: amount, description: row.payee,
                memo: "", suggestion: guess.map { .init(accountId: $0, source: .history) },
                possibleMatch: hint.match(value, on: day), payment: Self.payment(value, on: day, row.payee, waiting.filter { $0.currency == foreign[account]?.code ?? own }))
        }
        return .init(
            items: items, total: rows.count, nextCursor: start + page.count < rows.count ? page.last?.cursor : nil)
    }

    /// What the book already knows about one bank account.
    private struct Hints {
        let history: PayeeHistory
        private var free: [Money: [(day: Day, transaction: StoredTransaction, reach: Int)]] = [:]

        /// `taken` is what earlier lines of files stand for. Nil for a bank service,
        /// which leaves its own mark on a transaction.
        /// Only what has one of `amounts` can match, and a large book has a lot that has not.
        init(_ transactions: [StoredTransaction], account: Guid, amounts: Set<Money>, taken: Set<Guid>?) {
            var past: [(description: String, account: Guid)] = []
            for transaction in transactions {
                guard !transaction.voided, transaction.splits.contains(where: { $0.accountGuid == account }) else { continue }
                // What an invoice was paid with says nothing about a category.
                for split in transaction.splits where split.accountGuid != account && transaction.lots.isEmpty {
                    past.append((transaction.description, split.accountGuid))
                }
                let own = transaction.splits.filter { $0.accountGuid == account && amounts.contains(($0.quantity ?? $0.value).normalized()) }
                guard !own.isEmpty else { continue }
                // One with another bank id is known to be another purchase.
                let isFree = taken.map { !$0.contains(transaction.guid) } ?? (transaction.simplefinId == nil)
                guard isFree, let day = Day(String(transaction.date.prefix(10))) else { continue }
                // Paying off a card shows up there days later. The other bank has seen it, this one not yet.
                let isTransfer = transaction.splits.count == 2 && own[0].reconcileState == "n"
                    && transaction.splits.contains { $0.accountGuid != account && $0.reconcileState != "n" }
                for value in Set(own.map { ($0.quantity ?? $0.value).normalized() }) { free[value, default: []].append((day, transaction, isTransfer ? 7 : 3)) }
            }
            history = PayeeHistory(past)
        }

        /// The nearest with the same amount, three days away at most, or a week for a transfer.
        func match(_ amount: Money, on day: Day) -> PendingBankTransaction.PossibleMatch? {
            (free[amount.normalized()] ?? []).map { ($0, $0.day.days(to: day)) }.filter { $0.1 <= $0.0.reach }
                .min { $0.1 < $1.1 }.map { found, _ in
                    .init(
                        transactionId: found.transaction.guid, date: found.day,
                        description: found.transaction.description,
                        hasReceipt: PhoneBooks.isReceiptPath(found.transaction.docLink ?? ""))
                }
        }
    }

    private static func taken(by source: Guid, _ record: BankRecord) -> Set<Guid> {
        Set(record.rows.lazy.filter { $0.link == source }.compactMap(\.transaction))
    }

    /// Checks every decision before anything is written: all of them happen, or none.
    func commit(_ call: CommitPendingBankTransactions) async throws -> CommitPendingBankTransactions.Reply {
        guard !isRecording else {
            throw ToolFailure(
                code: .conflict, message: say("The last decision is still being saved. Try again in a moment."), retryable: true)
        }
        isRecording = true
        defer { isRecording = false }
        let (book, store) = try opened()
        try await settle(book)
        if let item = call.items.first(where: { $0.action == .pay }) {
            guard call.items.count == 1 else { throw Self.invalid(say("Payments are recorded one at a time.")) }
            return try await commitPayment(item, dryRun: call.dryRun == true, book, store)
        }
        let postable = Set(try await postable(in: store).map(\.account.guid))
        let transactions = Dictionary(
            try await store.transactions().map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
        let record = try record(of: book)
        let steps = try Self.plan(call.items, record, transactions, postable)
        guard call.dryRun != true else {
            return .init(
                results: steps.map { .init(id: $0.row.id, status: $0.reported, transactionId: $0.isDone ? $0.row.transaction : nil) },
                pending: record.pending(), dryRun: true)
        }

        let entries = try await inTheirCurrencies(steps.compactMap(\.entry), store)
        let saved = entries.isEmpty ? [] : try await saving { try await store.record(entries, ids: ids) }
        var next = saved.makeIterator()
        var settled: [Guid: (status: BankRecord.Status, transaction: Guid?)] = [:]
        for step in steps where !step.isDone {
            settled[step.row.id] = (step.status, step.entry == nil ? nil : next.next())
        }
        let after = try change(book) { record in
            for index in record.rows.indices {
                guard let (status, transaction) = settled[record.rows[index].id] else { continue }
                record.rows[index].status = status
                record.rows[index].transaction = transaction
            }
            return record
        }
        return .init(
            results: steps.map { step in
                .init(
                    id: step.row.id, status: step.reported,
                    transactionId: step.isDone ? step.row.transaction : settled[step.row.id]?.transaction)
            },
            pending: after.pending(), dryRun: false)
    }

    /// What came in pays an invoice, and what went out a bill.
    private func commitPayment(
        _ item: CommitPendingBankTransactions.Item, dryRun: Bool, _ book: String, _ store: BookStore
    ) async throws -> CommitPendingBankTransactions.Reply {
        let record = try record(of: book)
        guard let row = record.rows.first(where: { $0.id == item.id }), let account = record.account(of: row.link) else {
            throw ToolFailure(code: .notFound, message: say("That bank transaction is no longer here."), retryable: false)
        }
        guard let ids = item.documentIds, !ids.isEmpty else { throw Self.invalid(say("Choose an invoice or a bill.")) }
        if row.status == .imported, let done = row.transaction {
            return .init(results: [.init(id: row.id, status: .alreadyDone, transactionId: done)], pending: record.pending(), dryRun: dryRun)
        }
        guard row.status == .pending else {
            throw ToolFailure(code: .conflict, message: say("\"\(row.payee)\" was decided already."), retryable: false)
        }
        let value = try Money.parseExact(row.amount)
        var found: [BusinessDocument] = []
        for id in ids { found.append(try await find(id, in: store)) }
        guard found.allSatisfy({ (value.num > 0) == ($0.kind == .invoice) }) else {
            throw Self.invalid(value.num > 0 ? say("Money that came in cannot pay a bill.") : say("Money that went out cannot pay an invoice."))
        }
        guard !dryRun else {
            return .init(results: [.init(id: row.id, status: .imported)], pending: record.pending(), dryRun: true)
        }
        let transaction = try await settle(
            found, .init(
                // Its own id, so that trying again pays once.
                id: row.id, amount: value.num < 0 ? value.negated() : value, day: row.date, account: account,
                memo: String(row.payee.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)), isCleared: true,
                bankId: row.batch == nil ? row.bankId : nil, keepsRest: item.keepsRest == true), in: store)
        let after = try change(book) { record in
            guard let index = record.rows.firstIndex(where: { $0.id == row.id }) else { return record }
            record.rows[index].status = .imported
            record.rows[index].transaction = transaction
            return record
        }
        return .init(results: [.init(id: row.id, status: .imported, transactionId: transaction)], pending: after.pending(), dryRun: false)
    }

    private struct Step {
        let row: BankRecord.Row
        let action: CommitPendingBankTransactions.Item.Action
        /// Asked before, and done then.
        let isDone: Bool
        var entry: BankEntry?

        var status: BankRecord.Status {
            switch action {
            case .import, .pay: .imported
            case .match: .matched
            case .skip: .skipped
            case .restore: .pending
            }
        }

        var reported: CommitPendingBankTransactions.Reply.Status {
            if isDone { return .alreadyDone }
            return switch action {
            case .import, .pay: .imported
            case .match: .matched
            case .skip: .skipped
            case .restore: .restored
            }
        }
    }

    /// What goes to an account in another currency is turned into that, at the price nearest to the day.
    private func inTheirCurrencies(_ entries: [BankEntry], _ store: BookStore) async throws -> [BankEntry] {
        let foreign = try await store.foreignAccounts()
        guard !foreign.isEmpty else { return entries }
        let own = try await currency(of: store), table = try await store.currencyTable()
        return try entries.map { entry in
            guard case .add(let bankId, let date, let description, let account, let other, let amount, _, _) = entry else { return entry }
            let code = foreign[account]?.code ?? own, there = foreign[other]?.code ?? own
            guard code != own || there != code else { return entry }
            var quantity: Money?
            if there != code {
                guard let worth = try table.worth(of: amount.negated(), in: code, as: there, on: date), worth.num != 0 else {
                    throw Self.invalid(say("The book does not know what \(code) was worth in \(there). Add a price under Prices in Settings, or enter this one by hand."))
                }
                quantity = worth
            }
            return .add(
                bankId: bankId, date: date, description: description, account: account, other: other, amount: amount, currency: code == own ? nil : code,
                quantity: quantity)
        }
    }

    private static func plan(
        _ items: [CommitPendingBankTransactions.Item], _ record: BankRecord, _ transactions: [Guid: StoredTransaction],
        _ postable: Set<Guid>
    ) throws -> [Step] {
        func refuse(_ message: String) -> ToolFailure { ToolFailure(code: .conflict, message: message, retryable: false) }
        let rows = Dictionary(uniqueKeysWithValues: record.rows.map { ($0.id, $0) })
        var seen: Set<Guid> = [], claimed: Set<Guid> = []
        return try items.map { item in
            guard seen.insert(item.id).inserted else { throw invalid(say("The same bank transaction is listed twice.")) }
            guard let row = rows[item.id], let account = record.account(of: row.link) else {
                throw ToolFailure(
                    code: .notFound, message: say("That bank transaction is no longer here."), retryable: false)
            }
            var step = Step(row: row, action: item.action, isDone: false)
            if row.status == step.status {
                if item.action == .match, item.transactionId != row.transaction {
                    throw refuse(say("\"\(row.payee)\" is already matched to a different transaction."))
                }
                return Step(row: row, action: item.action, isDone: true)
            }
            if item.action == .restore {
                guard row.status == .skipped else {
                    throw refuse(say("\"\(row.payee)\" is already in your book, so it can't be restored."))
                }
                return step
            }
            guard row.status == .pending else {
                throw refuse(row.status == .skipped
                    ? say("\"\(row.payee)\" was skipped. Restore it first.") : say("\"\(row.payee)\" is already in your book."))
            }
            let amount = try Money.parseExact(row.amount)
            switch item.action {
            case .import:
                guard let other = item.accountId else { throw invalid(say("Choose an account for each import.")) }
                guard other != account else { throw invalid(say("Choose an account other than the bank account itself.")) }
                guard postable.contains(other), postable.contains(account) else {
                    throw ToolFailure(
                        code: .notFound, message: say("That account no longer exists or can't hold transactions."),
                        retryable: false)
                }
                let payee = row.payee.trimmingCharacters(in: .whitespacesAndNewlines)
                step.entry = .add(
                    // A file's line has no id that a bank service would know it by.
                    bankId: row.batch == nil ? row.bankId : nil, date: row.date,
                    description: payee.isEmpty ? say("Imported transaction") : String(payee.prefix(200)),
                    account: account, other: other, amount: amount)
            case .match:
                guard let id = item.transactionId, let there = transactions[id], !there.voided else {
                    throw ToolFailure(
                        code: .notFound, message: say("That transaction is no longer in your book."), retryable: false)
                }
                guard there.splits.contains(where: {
                    $0.accountGuid == account && ($0.quantity ?? $0.value).normalized() == amount.normalized()
                }) else { throw refuse(say("\"\(there.description)\" is not for the same amount in this account.")) }
                let isFree = row.batch == nil
                    ? there.simplefinId == nil || there.simplefinId == row.bankId : !taken(by: row.link, record).contains(id)
                guard claimed.insert(id).inserted, isFree else {
                    throw refuse(say("\"\(there.description)\" is already tied to another bank transaction."))
                }
                step.entry = .match(bankId: row.batch == nil ? row.bankId : nil, transaction: id, account: account)
            case .skip, .restore, .pay:
                break
            }
            return step
        }
    }
}
