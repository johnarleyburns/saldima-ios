// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// One bank transaction waiting for a decision.
public struct ReviewRow: Equatable, Identifiable, Sendable {
    public enum Choice: Equatable, Sendable {
        /// Something already in the book looks like the same purchase.
        case match(String)
        /// Ready to confirm.
        case category(String)
        case undecided
    }

    public let item: PendingBankTransaction
    public let title: String
    public let detail: String
    public let amount: String
    public let choice: Choice

    public var id: Guid { item.id }

    public var spoken: String {
        let said = switch amount.first {
        case "\u{2212}": "minus \(amount.dropFirst())"
        case "+": "plus \(amount.dropFirst())"
        default: amount
        }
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

    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let when: WhenText
    private let onSignedOut: @MainActor () -> Void

    private var waiting = Queue()
    private var skipped = Queue()
    private var chosen: [Guid: Guid] = [:]
    private var notTheSame: Set<Guid> = []
    /// Sent, or recorded. A list that was asked for before must not bring them back.
    private var away: Set<Guid> = []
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
        tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText = WhenText(),
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.tools = tools
        self.overview = overview
        self.clock = clock
        self.when = when
        self.onSignedOut = onSignedOut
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
        rows.filter { if case .category = $0.choice { true } else { false } }
    }

    private var book: String? { overview.overview?.book.id }

    private func rows(of queue: Queue, hiding hidden: Set<Guid>) -> [ReviewRow] {
        guard let overview = overview.overview, queue.book == overview.book.id else { return [] }
        let accounts = Dictionary(overview.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return queue.items.filter { !hidden.contains($0.id) }.map { item in
            let bank = accounts[item.accountId]
            return ReviewRow(
                item: item,
                title: item.description.isEmpty ? "No description" : item.description,
                detail: [when.shortDay(item.date, now: clock.now()), bank?.name]
                    .compactMap(\.self).joined(separator: " \u{B7} "),
                amount: AmountText.text(item.amount, currency: bank?.currency ?? overview.book.currency, sign: .both),
                choice: choice(for: item, accounts))
        }
    }

    private func choice(
        for item: PendingBankTransaction, _ accounts: [Guid: Overview.Account]
    ) -> ReviewRow.Choice {
        if let match = item.possibleMatch, !notTheSame.contains(item.id) {
            let end = match.hasReceipt ? "already in your book with a receipt." : "already in your book."
            return .match("Looks like \(match.description), \(when.shortDay(match.date, now: clock.now())), \(end)")
        }
        // An account that is gone cannot be confirmed.
        guard let id = chosen[item.id] ?? item.suggestion?.accountId, let account = accounts[id] else {
            return .undecided
        }
        return .category(account.name)
    }

    // MARK: Loading

    /// When the tab appears, and when another book was opened.
    public func load() async {
        if waiting.book != book {
            waiting = Queue()
            skipped = Queue()
            chosen = [:]
            notTheSame = []
            away = []
            count = nil
            lastSkipped = nil
            trouble = nil
        }
        await fetch(.pending, from: nil)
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

    private func fetch(_ status: ListPendingBankTransactions.Status, from cursor: String?) async {
        guard let book, book.isEmpty else { return }
        let turn = turns[status, default: 0] + 1
        turns[status] = turn
        do {
            let page = try await tools.call(ListPendingBankTransactions(status: status, cursor: cursor))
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
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            if turn == turns[status], let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: Deciding

    public func choose(_ account: Guid, for id: Guid) { chosen[id] = account }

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
        guard case .category = row.choice, let account = chosen[row.id] ?? row.item.suggestion?.accountId
        else { return nil }
        return .import(row.id, to: account)
    }

    @discardableResult
    private func commit(_ items: [CommitPendingBankTransactions.Item]) async -> Bool {
        guard !items.isEmpty, let book else { return false }
        // One that comes back was away all along.
        let ids = Set(items.filter { $0.action != .restore }.map(\.id))
        away.formUnion(ids)
        problem = nil
        do {
            let reply = try await tools.call(CommitPendingBankTransactions(items: items))
            guard book == self.book else { return true }
            count = reply.pending
            if items.contains(where: { $0.action == .import || $0.action == .match }) {
                await overview.refreshAfterChange()
            }
            return true
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            guard book == self.book else { return false }
            away.subtract(ids)
            problem = switch LoadTrouble(error) {
            case .offline: "No connection. Nothing was recorded, or Saldima could not say so. Try again when you are online."
            case .refused(let message): message
            default: "That was not recorded. Please try again."
            }
        }
        return false
    }
}
