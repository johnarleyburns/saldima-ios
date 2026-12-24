// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The Accounts screen: what was last known at once, then what is true now.
@MainActor
@Observable
public final class OverviewModel {
    public struct Totals: Equatable, Sendable {
        public let netWorth: String
        /// The main groups, in the order an accountant reads them.
        public let groups: [Group]
        /// What the income figures cover.
        public let period: String
        /// Set when something could not be counted.
        public let caveat: String?
    }

    public struct Group: Equatable, Identifiable, Sendable {
        public let name: String
        public let amount: String
        public let needsFixing: Bool

        public var id: String { name }
        public var spoken: String {
            let said = amount.hasPrefix("\u{2212}") ? "minus \(amount.dropFirst())" : amount
            return needsFixing ? "\(name), \(said), needs fixing" : "\(name), \(said)"
        }
    }

    public private(set) var overview: Overview?
    /// When the numbers on the screen were true.
    public private(set) var updatedAt: Date?
    public private(set) var trouble: LoadTrouble?
    public private(set) var isLoading = false
    public var showsAll = false
    /// Branches of the tree that were opened or closed by hand.
    private var turned: Set<Guid> = []

    private let tools: any ToolCaller
    private let cache: SecureCache
    private let clock: any Clock
    private let when: WhenText
    private let onSignedOut: @MainActor () -> Void
    private var loading: Task<Void, Never>?
    /// Goes up when another book is opened. Answers from before are dropped.
    private var turn = 0

    public init(
        tools: any ToolCaller,
        cache: SecureCache,
        clock: any Clock,
        when: WhenText = WhenText(),
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.tools = tools
        self.cache = cache
        self.clock = clock
        self.when = when
        self.onSignedOut = onSignedOut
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

    /// The one date on the first screen. The rest are a tap away.
    public var asOf: String? {
        updatedAt.map { BookDates(when: when, now: clock.now()).asOf($0) }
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

    /// Nil until something is known: an unknown balance is never shown as zero.
    public var totals: Totals? {
        guard let overview else { return nil }
        let currency = overview.book.currency
        return Totals(
            netWorth: AmountText.text(overview.totals.netWorth, currency: currency),
            groups: Self.groups(overview.summary, currency: currency),
            period: "Income, expenses and net profit since \(when.fullDay(overview.summary.incomeFrom)).",
            caveat: overview.totals.complete
                ? nil : "Some foreign balances have no exchange rate and are not counted."
        )
    }

    private static func groups(_ summary: Overview.Summary, currency: String) -> [Group] {
        [
            ("Assets", summary.assets), ("Liabilities", summary.liabilities), ("Equity", summary.equity),
            ("Income", summary.income), ("Expenses", summary.expenses), ("Net profit", summary.netProfit),
            ("Imbalance", summary.imbalance),
        ].map { name, amount in
            Group(
                name: name, amount: AmountText.text(amount, currency: currency),
                needsFixing: name == "Imbalance" && AmountText.direction(amount) != .zero)
        }
    }

    /// The line under the title when the numbers may be old.
    public var staleness: String? {
        guard let trouble, let updatedAt else { return nil }
        return "\(trouble.short) Balances from \(when.moment(updatedAt, now: clock.now()))."
    }

    private func fetch(_ turn: Int) async {
        do {
            let fresh = try await tools.call(GetOverview())
            guard turn == self.turn else { return }
            overview = fresh
            updatedAt = clock.now()
            trouble = nil
            await cache.keep(fresh, as: .overview)
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) { trouble = found }
        }
    }
}
