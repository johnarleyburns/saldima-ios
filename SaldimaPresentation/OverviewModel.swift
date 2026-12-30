// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The Accounts screen: what was last known at once, then what is true now.
@MainActor
@Observable
public final class OverviewModel {
    /// The first screen: a balance sheet and an income statement, as short as they get.
    public struct Totals: Equatable, Sendable {
        public let balance: Statement
        public let income: Statement
        /// Money that nobody has placed. Empty, as it should be.
        public let unplaced: [Unplaced]
        /// Set when something could not be counted.
        public let caveat: String?
    }

    public struct Statement: Equatable, Sendable {
        /// The day it is of, or the days it covers.
        public let period: String
        public let lines: [Line]
        public let total: Line
    }

    /// An account of GnuCash's own, like "Imbalance-USD", that something is left in.
    public struct Unplaced: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let line: Line
    }

    public struct Line: Equatable, Identifiable, Sendable {
        public let name: String
        public let amount: String

        public var id: String { name }
        public var spoken: String {
            "\(name), \(AmountText.spoken(amount))"
        }
    }

    public private(set) var overview: Overview?
    /// When the numbers on the screen were true.
    public private(set) var updatedAt: Date?
    public private(set) var trouble: LoadTrouble?
    public private(set) var isLoading = false
    public var showsAll = false
    /// Goes up when something was recorded, for screens that show a part of the book.
    public private(set) var changes = 0
    /// Branches of the tree that were opened or closed by hand.
    private var turned: Set<Guid> = []

    private let tools: any ToolCaller
    private let cache: SecureCache
    private let clock: any Clock
    private let when: WhenText
    private var loading: Task<Void, Never>?
    /// Goes up when another book is opened. Answers from before are dropped.
    private var turn = 0

    public init(
        tools: any ToolCaller,
        cache: SecureCache,
        clock: any Clock,
        when: WhenText = WhenText()
    ) {
        self.tools = tools
        self.cache = cache
        self.clock = clock
        self.when = when
    }

    /// When the screen appears.
    public func load() async {
        if overview == nil, let kept = await cache.kept(Overview.self, as: .overview), overview == nil {
            overview = kept.value
            updatedAt = kept.savedAt
        }
        await refresh()
    }

    /// Pull to refresh. Asking twice waits for the same answer.
    public func refresh() async {
        if let loading { return await loading.value }
        let turn = turn
        let task = Task { await fetch(turn) }
        loading = task
        isLoading = true
        await task.value
        guard turn == self.turn else { return }
        loading = nil
        isLoading = false
    }

    /// After something was recorded. An answer already on its way may be older
    /// than that, so it is waited for and then asked again.
    public func refreshAfterChange() async {
        changes += 1
        if let loading { await loading.value }
        await refresh()
    }

    /// Another book was opened. Nothing of the old one stays on the screen.
    public func startOver() async {
        turn += 1
        loading = nil
        overview = nil
        updatedAt = nil
        trouble = nil
        showsAll = false
        turned = []
        await refresh()
    }

    public var bookName: String? { overview?.book.name }

    public func account(_ id: Guid) -> Overview.Account? {
        overview?.accounts.first { $0.id == id }
    }

    /// The ones that can be reconciled, or have checks.
    public func accounts(for feature: Feature) -> [Overview.Account] {
        let types = feature == .checks ? ["BANK"] : ActivityModel.kindsWithStatements
        // Banks and cards first, because they have statements more often than anything else one owns.
        func rank(_ account: Overview.Account) -> Int { types.firstIndex(of: account.type) ?? types.count }
        return (overview?.accounts ?? []).filter { types.contains($0.type) && !$0.placeholder && !$0.hidden }.sorted { (rank($0), $0.path) < (rank($1), $1.path) }
    }

    public var tree: AccountTree {
        AccountTree(overview?.accounts ?? [], showsAll: showsAll, turned: turned)
    }

    public func turn(_ branch: Guid) {
        turned.formSymmetricDifference([branch])
    }

    public func openAll() {
        turned = AccountTree.turned(overview?.accounts ?? [], toShow: true)
    }

    public func closeAll() {
        turned = AccountTree.turned(overview?.accounts ?? [], toShow: false)
    }

    /// The accounts kept against a bank, each with its own dates.
    public var accountDates: [AccountDates] {
        let dates = BookDates(when: when, now: clock.now())
        return (overview?.accounts ?? []).compactMap { account in
            dates.line(for: account).map { AccountDates(id: account.id, name: account.name, line: $0) }
        }
    }

    /// How current everything on the screen is.
    public var dates: [DateFact] {
        guard let overview, let updatedAt else { return [] }
        return BookDates(when: when, now: clock.now())
            .facts(overview.freshness, downloadedAt: updatedAt)
    }

    /// "Updated today, 1:45 PM", and when the bank last answered if there is one.
    public var update: (book: String, bank: String?)? {
        guard let overview, let updatedAt else { return nil }
        let now = clock.now()
        return (
            say("Updated \(when.moment(updatedAt, now: now))"),
            overview.freshness.bankUpdatedAt.map { say("Bank \(when.moment($0.date, now: now))") })
    }

    /// Nil until something is known: an unknown balance is never shown as zero.
    public var totals: Totals? {
        guard let overview, updatedAt != nil else { return nil }
        func line(_ name: String, _ amount: Amount) -> Line {
            Line(name: name, amount: AmountText.text(amount, currency: overview.book.currency))
        }
        let (totals, summary) = (overview.totals, overview.summary)
        return Totals(
            // The three that add up: what there is, less what is owed.
            balance: Statement(
                period: when.fullDay(overview.asOf),
                lines: [line(say("Assets"), totals.assets), line(say("Liabilities"), totals.liabilities)],
                total: line(say("Net worth"), totals.netWorth)),
            income: Statement(
                period: say("\(when.fullDay(summary.incomeFrom)) to today"),
                lines: [line(say("Income"), summary.income), line(say("Expenses"), summary.expenses)],
                total: line(say("Net profit"), summary.netProfit)),
            unplaced: overview.accounts.filter {
                LocalBook.isUnplaced($0.name) && AmountText.direction($0.balance) != .zero
            }.map { account in
                Unplaced(id: account.id, line: Line(
                    name: account.name, amount: AmountText.text(account.balance, currency: account.currency)))
            },
            caveat: totals.complete
                ? nil : say("Some foreign balances have no exchange rate and are not counted."))
    }

    /// The line under the title when the numbers may be old.
    public var staleness: String? {
        guard let trouble, let updatedAt else { return nil }
        return say("\(trouble.short) Balances from \(when.moment(updatedAt, now: clock.now())).")
    }

    private func fetch(_ turn: Int) async {
        do {
            let fresh = try await tools.call(GetOverview())
            guard turn == self.turn else { return }
            overview = fresh
            updatedAt = clock.now()
            trouble = nil
            await cache.keep(fresh, as: .overview)
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) { trouble = found }
        }
    }
}
