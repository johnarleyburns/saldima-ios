// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// One bank transaction waiting for a decision.
/// Something in the book that a person can tie a bank transaction to.
public struct Twin: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let title: String
    public let day: String
}

public struct ReviewRow: Equatable, Identifiable, Sendable {
    public enum Choice: Equatable, Sendable {
        /// Something already in the book looks like the same purchase.
        case match(String)
        /// Ready to confirm.
        case category(String)
        /// It pays an invoice or a bill.
        case payment(String)
        case undecided
    }

    public let item: PendingBankTransaction
    public let title: String
    public let detail: String
    public let amount: String
    public let choice: Choice
    /// Who chose the category, when that was an assistant.
    public let note: String?
    /// An assistant had doubts, so a person looks at it.
    public let isDoubtful: Bool

    public var id: Guid { item.id }

    var isPayment: Bool { if case .payment = choice { true } else { false } }

    public var spoken: String {
        let said = AmountText.spoken(amount)
        return "\(title), \(said), \(detail)"
    }
}

/// The Review tab: what the bank sent, and what to do with each.
///
/// A decision takes its row away at once. If the server did not take it, the row
/// comes back where it was.
@MainActor
@Observable
public final class ReviewModel {
    public private(set) var trouble: LoadTrouble?
    /// Why the last decision was not recorded. The view clears it once it was read.
    public var problem: String?
    /// The last one skipped, for as long as it can be undone from the list.
    public private(set) var lastSkipped: PendingBankTransaction?

    /// While "Match all" works through the queue.
    public private(set) var isMatchingAll = false
    /// What "Match all" did, until the next time.
    public private(set) var matchedAll: String?

    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let when: WhenText

    private var waiting = Queue()
    private var skipped = Queue()
    private var chosen: [Guid: Guid] = [:]
    private var notTheSame: Set<Guid> = []
    /// Invoices and bills that a person chose.
    private var paying: [Guid: [Guid]] = [:]
    /// Those whose rest stays with the customer or vendor.
    private var keeping: Set<Guid> = []
    /// The ones that wait for money, and what to do when one was paid.
    var openDocuments: @MainActor (BusinessKind) -> [ListBusiness.Document] = { _ in [] }
    var onPaid: @MainActor () async -> Void = {}
    /// What an assistant said, and which one.
    private var advice: [Guid: (answer: CategoryQuestion.Answer, name: String)] = [:]

    /// How far an assistant has come.
    public private(set) var asking: String?
    /// What it did, until the next time.
    public private(set) var asked: String?
    public private(set) var askingProblem: String?
    /// Sent, or recorded. A list that was asked for before must not bring them back.
    private var away: Set<Guid> = []
    /// Of these, the ones on their way.
    private var sending: Set<Guid> = []
    /// The server's own count after a decision or a refresh.
    private var count: Int?
    /// Only the newest request for each list counts.
    private var turns: [ListPendingBankTransactions.Status: Int] = [:]

    private struct Queue {
        /// The book these belong to. Nothing shows in another one.
        var book: String?
        var items: [PendingBankTransaction] = []
        var cursor: String?
        var isKnown = false
    }

    public init(
        tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText = WhenText()
    ) {
        self.tools = tools
        self.overview = overview
        self.clock = clock
        self.when = when
    }

    // MARK: What shows

    public var rows: [ReviewRow] { rows(of: waiting, hiding: away) }
    public var skippedRows: [ReviewRow] { rows(of: skipped, hiding: []) }
    public var isKnown: Bool { waiting.isKnown && waiting.book == book }
    public var isSkippedKnown: Bool { skipped.isKnown && skipped.book == book }
    public var hasMore: Bool { isKnown && waiting.cursor != nil }
    public var hasMoreSkipped: Bool { isSkippedKnown && skipped.cursor != nil }

    /// For the badge: the server's count, not what happens to be loaded.
    public var pending: Int {
        if waiting.book == book, let count { return count }
        return overview.overview?.bank.pending ?? 0
    }

    public var hasBank: Bool { (overview.overview?.bank.links ?? 0) > 0 }

    /// The ones "Confirm all" would record. Never one that may already be in the
    /// book: that needs a person.
    public var ready: [ReviewRow] {
        rows.filter { if case .category = $0.choice { !$0.isDoubtful } else { false } }
    }

    /// How many of the ones on the screen look like something in the book.
    public var matchable: Int {
        rows.count { if case .match = $0.choice { true } else { false } }
    }

    var currency: String { overview.overview?.book.currency ?? "USD" }
    func currency(of account: Guid) -> String { overview.account(account)?.currency ?? currency }

    private var book: String? { overview.overview?.book.id }

    private func rows(of queue: Queue, hiding hidden: Set<Guid>) -> [ReviewRow] {
        guard let overview = overview.overview, queue.book == overview.book.id else { return [] }
        let accounts = Dictionary(overview.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return queue.items.filter { !hidden.contains($0.id) }.map { item in
            let bank = accounts[item.accountId]
            let advice = chosen[item.id] == nil && item.suggestion == nil ? advice[item.id] : nil
            return ReviewRow(
                item: item,
                title: item.description.isEmpty ? say("No description") : item.description,
                detail: [when.shortDay(item.date, now: clock.now()), bank?.name]
                    .compactMap(\.self).joined(separator: " \u{B7} "),
                amount: AmountText.text(item.amount, currency: bank?.currency ?? overview.book.currency, sign: .both),
                choice: choice(for: item, accounts),
                note: advice.map { $0.answer.isSure ? say("Suggested by \($0.name)") : say("\($0.name) is not sure") },
                isDoubtful: advice.map { !$0.answer.isSure } ?? false)
        }
    }

    private func choice(
        for item: PendingBankTransaction, _ accounts: [Guid: Overview.Account]
    ) -> ReviewRow.Choice {
        if let match = item.possibleMatch, !notTheSame.contains(item.id) {
            let day = when.shortDay(match.date, now: clock.now())
            return .match(match.hasReceipt
                ? say("Looks like \(match.description), \(day), already in your book with a receipt.")
                : say("Looks like \(match.description), \(day), already in your book."))
        }
        if let found = payment(of: item) {
            let numbers = found.numbers.joined(separator: ", ")
            let words = switch (found.kind, found.numbers.count) {
            case (.invoice, 1): say("Pays invoice \(numbers)")
            case (.invoice, _): say("Pays invoices \(numbers)")
            case (.bill, 1): say("Pays bill \(numbers)")
            case (.bill, _): say("Pays bills \(numbers)")
            case (.voucher, _): say("Pays back expense voucher \(numbers)")
            }
            return .payment(words
                + (found.partner.isEmpty ? "" : ", \(found.partner)"))
        }
        // An account that is gone cannot be confirmed.
        guard let id = category(of: item), let account = accounts[id] else {
            return .undecided
        }
        return .category(account.name)
    }

    /// A person's choice comes first, of either sort.
    private func payment(of item: PendingBankTransaction) -> PendingBankTransaction.Payment? {
        guard chosen[item.id] == nil else { return nil }
        guard let ids = paying[item.id] else { return item.payment }
        // One of them may have been paid by something else since.
        guard let (kind, found) = Self.kinds(of: item).lazy.map({ kind in (kind, self.openDocuments(kind).filter { ids.contains($0.id) }) })
            .first(where: { $0.1.count == ids.count }) else { return nil }
        var names: [String] = []
        for one in found where !one.partnerName.isEmpty && !names.contains(one.partnerName) { names.append(one.partnerName) }
        return .init(documentIds: found.map(\.id), kind: kind, numbers: found.map(\.number), partner: names.joined(separator: ", "))
    }

    private static func kinds(of item: PendingBankTransaction) -> [BusinessKind] {
        AmountText.direction(item.amount) == .positive ? [.invoice] : [.bill, .voucher]
    }

    /// Accounts to choose from, and before them the invoices or bills that this can pay.
    public func choices(for row: ReviewRow, search: String) -> CategoryList {
        let accounts = CategoryList(overview.overview?.accounts ?? [], for: row.item, search: search)
        guard let paid = try? Money.parseExact(row.item.amount.rawValue.replacing("-", with: "")) else { return accounts }
        let sections = Self.kinds(of: row.item).map { kind in
            CategoryList.Section(
                title: kind.pick(say("Open invoices"), say("Open bills"), say("Open expense vouchers")), rows: open(kind, atLeast: paid, currency(of: row.item.accountId), search))
        }.filter { !$0.rows.isEmpty }
        return sections.isEmpty ? accounts : CategoryList(sections + accounts.sections)
    }

    private func open(_ kind: BusinessKind, atLeast paid: Money, _ currency: String, _ search: String) -> [CategoryList.Row] {
        openDocuments(kind).filter { one in
            // The bank's money is in the currency of its account.
            guard one.currency == currency else { return false }
            guard let open = try? Money.parseExact(one.open.rawValue), let left = try? Money.subtract(open, paid), left.num >= 0 else { return false }
            return search.isEmpty || "\(one.partnerName) \(one.number)".localizedCaseInsensitiveContains(search)
        }.map { one in
            CategoryList.Row(
                id: one.id, name: "\(one.number)  \(one.partnerName)",
                place: say("\(AmountText.text(one.open, currency: currency)) open, \(when.fullDay(one.opened))"))
        }
    }

    /// For one deposit that pays several invoices. Nil when they are not worth it.
    public func several(for row: ReviewRow) -> SeveralModel? {
        let kind = Self.kinds(of: row.item)[0], currency = self.currency(of: row.item.accountId), open = openDocuments(kind).filter { $0.currency == currency }
        guard !open.isEmpty, let paid = try? Money.parseExact(row.item.amount.rawValue.replacing("-", with: "")),
              let sum = BusinessModel.sum(open.map(\.open)), let left = try? Money.subtract(sum, paid), open.count > 1 || left.num < 0 else { return nil }
        return SeveralModel(paid, kind, open, chosen: Set(payment(of: row.item)?.documentIds ?? []), currency: currency, when: when) { [weak self] in
            self?.paying[row.id] = $0
            self?.chosen[row.id] = nil
            if $1 { self?.keeping.insert(row.id) } else { self?.keeping.remove(row.id) }
        }
    }

    private func category(of item: PendingBankTransaction) -> Guid? {
        chosen[item.id] ?? item.suggestion?.accountId ?? advice[item.id]?.answer.account
    }

    // MARK: Asking an assistant

    /// How many of the ones on the screen the book itself says nothing about.
    public var undecided: Int { rows.count { $0.choice == .undecided } }

    /// Lets an assistant suggest categories for whatever has none, the whole queue
    /// long. It records nothing.
    public func ask(_ assistant: any Assistant) async {
        guard asking == nil, !isMatchingAll, let book, let currency = overview.overview?.book.currency else { return }
        asking = say("Asking \(assistant.name)")
        (asked, askingProblem) = (nil, nil)
        defer { asking = nil }
        guard await loadWholeQueue(), book == self.book, let accounts = overview.overview?.accounts else { return }
        // The same shop is asked about once.
        let open = Dictionary(grouping: rows.filter { $0.choice == .undecided }, by: { CategoryQuestion.Name($0.item) })
        let names = open.keys.filter { !$0.text.isEmpty }.sorted { ($0.text, $0.isMoneyIn ? 1 : 0) < ($1.text, $1.isMoneyIn ? 1 : 0) }
        var found = 0
        do {
            for start in stride(from: 0, to: names.count, by: CategoryQuestion.most) {
                if start > 0 { asking = say("Asking \(assistant.name). \(count: start) of \(count: names.count) done.") }
                let question = CategoryQuestion(
                    Array(names[start..<min(start + CategoryQuestion.most, names.count)]), accounts, currency: currency)
                let answers = try question.read(try await assistant.answer(try question.question()))
                guard book == self.book else { return }
                for (name, answer) in answers {
                    // An account is not its own category.
                    for row in open[name] ?? [] where row.item.accountId != answer.account {
                        advice[row.id] = (answer, assistant.name)
                        found += 1
                    }
                }
            }
        } catch is CancellationError {
        } catch {
            askingProblem = (error as? AssistantTrouble ?? .unreadable).text(assistant.name)
        }
        asked = found == 0 && askingProblem != nil ? nil
            : found == 1 ? say("\(assistant.name) suggested 1 category.") : say("\(assistant.name) suggested \(count: found) categories.")
    }

    // MARK: Loading

    /// When the tab appears, and when another book was opened.
    public func load() async {
        if waiting.book != book {
            startOver()
        }
        await fetch(.pending, from: nil)
    }

    /// Something was decided elsewhere, which can bring a row back.
    func loadAgain() async {
        away.formIntersection(sending)
        await load()
    }

    /// Forgets every decision: for another book, or for this one as it was before.
    func startOver() {
        waiting = Queue()
        skipped = Queue()
        chosen = [:]
        notTheSame = []
        paying = [:]
        keeping = []
        advice = [:]
        (asked, askingProblem) = (nil, nil)
        away = []
        count = nil
        lastSkipped = nil
        matchedAll = nil
        trouble = nil
    }

    public func loadMore() async {
        guard hasMore else { return }
        await fetch(.pending, from: waiting.cursor)
    }

    public func loadSkipped() async { await fetch(.skipped, from: nil) }

    public func loadMoreSkipped() async {
        guard hasMoreSkipped else { return }
        await fetch(.skipped, from: skipped.cursor)
    }

    private func fetch(
        _ status: ListPendingBankTransactions.Status, from cursor: String?, limit: Int? = nil
    ) async {
        guard let book else { return }
        let turn = turns[status, default: 0] + 1
        turns[status] = turn
        do {
            let page = try await tools.call(ListPendingBankTransactions(status: status, limit: limit, cursor: cursor))
            // A newer request, or another book.
            guard turn == turns[status], book == self.book else { return }
            let known = cursor == nil ? [] : (status == .pending ? waiting : skipped).items
            let ids = Set(known.map(\.id))
            let queue = Queue(
                book: book, items: known + page.items.filter { !ids.contains($0.id) },
                cursor: page.nextCursor, isKnown: true)
            if status == .pending {
                waiting = queue
                count = page.total
            } else {
                skipped = queue
            }
            trouble = nil
        } catch {
            if turn == turns[status], let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: Deciding

    /// An account, or an open invoice or bill.
    public func choose(_ choice: Guid, for id: Guid) {
        if BusinessKind.allCases.contains(where: { openDocuments($0).contains { $0.id == choice } }) {
            (paying[id], chosen[id]) = ([choice], nil)
        } else {
            (chosen[id], paying[id]) = (choice, nil)
        }
        keeping.remove(id)
    }

    public func pay(_ id: Guid) async {
        guard let row = rows.first(where: { $0.id == id }), case .payment = row.choice, let found = payment(of: row.item),
              await commit([.pay(id, found.documentIds, keepsRest: keeping.contains(id))]) else { return }
        paying[id] = nil
        keeping.remove(id)
        await onPaid()
        // Another deposit of the same amount may have been offered the same invoice.
        await fetch(.pending, from: nil)
    }

    public func isNotTheSame(_ id: Guid) { notTheSame.insert(id) }

    public func confirm(_ id: Guid) async {
        guard let row = rows.first(where: { $0.id == id }), let item = importing(row) else { return }
        await commit([item])
    }

    /// Every one that has a category, all or none.
    public func confirmReady() async {
        // The server takes this many at a time.
        await commit(ready.prefix(200).compactMap { importing($0) })
    }

    public func match(_ id: Guid) async {
        guard let match = rows.first(where: { $0.id == id })?.item.possibleMatch else { return }
        await commit([.match(id, with: match.transactionId)])
    }

    /// What the book has in the same account for the same amount, the nearest day first. For a check, say, that was paid weeks later.
    public func twins(of id: Guid) async -> [Twin] {
        guard let item = rows.first(where: { $0.id == id })?.item else { return [] }
        let size = Amount(item.amount.rawValue.hasPrefix("-") ? String(item.amount.rawValue.dropFirst()) : item.amount.rawValue)
        guard let size, let found = try? await tools.call(SearchTransactions(accountId: item.accountId, minAmount: size, maxAmount: size)).transactions else { return [] }
        let isIn = AmountText.direction(item.amount) == .positive
        return found.filter { one in
            !one.voided && one.splits.contains {
                $0.accountGuid == item.accountId && $0.reconcileState != .reconciled && (AmountText.direction($0.quantity ?? $0.amount) == .positive) == isIn
            }
        }
        .sorted { item.date.days(to: $0.date) < item.date.days(to: $1.date) }
        .map { .init(id: $0.guid, title: $0.description.isEmpty ? say("No description") : $0.description, day: when.day($0.date, now: clock.now())) }
    }

    public func match(_ id: Guid, with twin: Guid) async { await commit([.match(id, with: twin)]) }

    /// Ties everything that looks like a copy to what is in the book, the whole
    /// queue long. It adds nothing to the book.
    ///
    /// Two at the bank can look like the same one in the book. The nearer gets
    /// it, and the server then finds the other its own, or none. So a purchase
    /// that is in the book once is never used for two.
    public func matchAll() async {
        guard !isMatchingAll, let book else { return }
        isMatchingAll = true
        matchedAll = nil
        defer { isMatchingAll = false }
        var matched = 0
        while await loadWholeQueue(), book == self.book {
            let round = Self.nearest(rows)
            guard !round.isEmpty else { break }
            var isDone = true
            for start in stride(from: 0, to: round.count, by: Self.most) {
                let part = Array(round[start..<min(start + Self.most, round.count)])
                isDone = await commit(part, thenRefresh: false)
                guard isDone else { break }
                matched += part.count
            }
            guard isDone else { break }
        }
        guard matched > 0, book == self.book else { return }
        matchedAll = matched == 1 ? say("Matched 1 to your book.") : say("Matched \(count: matched) to your book.")
        await overview.refreshAfterChange()
    }

    /// Records these as they are shown: tied to what is in the book, or with their
    /// category. True when none of them waits any more.
    func settle(_ ids: Set<Guid>) async -> Bool {
        guard asking == nil, !isMatchingAll, let book else { return false }
        while await loadWholeQueue(), book == self.book {
            let open = rows.filter { ids.contains($0.id) }
            if open.isEmpty { return true }
            // What the book has comes first: a row can lose its twin to a nearer one, and is then something new.
            var round = Self.nearest(open)
            if round.isEmpty { round = open.filter { !$0.isDoubtful }.compactMap(importing) }
            guard !round.isEmpty, await commit(Array(round.prefix(Self.most)), thenRefresh: false) else { return false }
        }
        return false
    }

    /// The rows with these ids, in the order of their days, and whether each is decided.
    func rows(_ ids: Set<Guid>) -> [ReviewRow] { rows.filter { ids.contains($0.id) }.reversed() }

    func loadAll() async -> Bool { await loadWholeQueue() }

    /// The most the server takes, or gives, at a time.
    private static let most = 200

    private func loadWholeQueue() async -> Bool {
        await fetch(.pending, from: nil, limit: Self.most)
        while trouble == nil, let cursor = waiting.cursor {
            await fetch(.pending, from: cursor, limit: Self.most)
            guard waiting.cursor != cursor else { return false }
        }
        return trouble == nil && isKnown
    }

    /// One bank transaction for each in the book: the one closest in time.
    private static func nearest(_ rows: [ReviewRow]) -> [CommitPendingBankTransactions.Item] {
        var best: [Guid: (row: ReviewRow, days: Int)] = [:]
        var order: [Guid] = []
        for row in rows {
            guard case .match = row.choice, let match = row.item.possibleMatch else { continue }
            let days = row.item.date.days(to: match.date)
            if let other = best[match.transactionId] {
                if days >= other.days { continue }
            } else {
                order.append(match.transactionId)
            }
            best[match.transactionId] = (row, days)
        }
        return order.compactMap { id in best[id].map { .match($0.row.id, with: id) } }
    }

    public func skip(_ id: Guid) async {
        guard let item = rows.first(where: { $0.id == id })?.item, await commit([.skip(id)]) else { return }
        lastSkipped = item
        skipped.isKnown = false
    }

    public func undoSkip() async {
        guard let item = lastSkipped else { return }
        lastSkipped = nil
        if await !restore(item.id) { lastSkipped = item }
    }

    /// Brings a skipped one back to be reviewed.
    @discardableResult
    public func restore(_ id: Guid) async -> Bool {
        guard await commit([.restore(id)]) else { return false }
        skipped.items.removeAll { $0.id == id }
        away.remove(id)
        await fetch(.pending, from: nil)
        return true
    }

    private func importing(_ row: ReviewRow) -> CommitPendingBankTransactions.Item? {
        guard case .category = row.choice, let account = category(of: row.item)
        else { return nil }
        return .import(row.id, to: account)
    }

    @discardableResult
    private func commit(
        _ items: [CommitPendingBankTransactions.Item], thenRefresh: Bool = true
    ) async -> Bool {
        guard !items.isEmpty, let book else { return false }
        // One that comes back was away all along.
        let ids = Set(items.filter { $0.action != .restore }.map(\.id))
        away.formUnion(ids)
        sending.formUnion(ids)
        defer { sending.subtract(ids) }
        problem = nil
        do {
            let reply = try await tools.call(CommitPendingBankTransactions(items: items))
            guard book == self.book else { return true }
            count = reply.pending
            if thenRefresh, items.contains(where: { $0.action == .import || $0.action == .match }) {
                await overview.refreshAfterChange()
            }
            return true
        } catch {
            guard book == self.book else { return false }
            away.subtract(ids)
            problem = switch LoadTrouble(error) {
            case .offline: say("No connection. Nothing was recorded, or Saldima could not say so. Try again when you are online.")
            case .refused(let message): message
            default: say("That was not recorded. Please try again.")
            }
        }
        return false
    }
}
