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
        public let assets: String
        public let owed: String
        /// Set when something could not be counted.
        public let caveat: String?
    }

    public private(set) var overview: Overview?
    /// When the numbers on the screen were true.
    public private(set) var updatedAt: Date?
    public private(set) var trouble: LoadTrouble?
    public private(set) var isLoading = false
    public var showsAll = false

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

    /// Another book was opened. Nothing of the old one stays on the screen.
    public func startOver() async {
        turn += 1
        loading = nil
        overview = nil
        updatedAt = nil
        trouble = nil
        showsAll = false
        await refresh()
    }

    public var bookName: String? { overview?.book.name }

    public var accounts: AccountList {
        let dates = BookDates(when: when, now: clock.now())
        return AccountList(overview?.accounts ?? [], showsAll: showsAll, dates: dates.line)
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
            assets: AmountText.text(overview.totals.assets, currency: currency),
            owed: AmountText.text(overview.totals.liabilities, currency: currency),
            caveat: overview.totals.complete
                ? nil : "Some foreign balances have no exchange rate and are not counted."
        )
    }

    /// The line under the title when the numbers may be old.
    public var staleness: String? {
        guard let trouble, let updatedAt else { return nil }
        let reason: String = switch trouble {
        case .offline: "Offline."
        case .serverBusy: "Saldima is not answering."
        default: "Could not update."
        }
        return "\(reason) Balances from \(when.moment(updatedAt, now: clock.now()))."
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
