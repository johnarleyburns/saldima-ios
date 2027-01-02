// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// One line of an account.
public struct ActivityRow: Equatable, Identifiable, Sendable {
    public let entry: AccountActivity.Entry
    public let title: String
    /// Where the money came from or went, and the balance afterwards.
    public let detail: String
    public let amount: String

    public var id: Guid { entry.splitId }

    public func header(currency: String) -> TransactionHeader {
        TransactionHeader(
            id: entry.transactionId, title: title, amount: amount, date: entry.date, currency: currency,
            isVoided: entry.voided, hasReceipt: entry.hasReceipt)
    }

    /// For VoiceOver: signs on their own are easily missed.
    public var spoken: String {
        let said = AmountText.spoken(amount)
        let parts: [String?] = [title, said, detail, entry.hasReceipt ? say("has a receipt") : nil]
        return parts.compactMap(\.self).joined(separator: ", ")
    }
}

public struct ActivityDay: Equatable, Identifiable, Sendable {
    public let id: Day
    public let title: String
    public let rows: [ActivityRow]
}

/// One account: its newest transactions at once, and older ones as they are reached.
@MainActor
@Observable
public final class ActivityModel {
    public let account: Overview.Account
    public private(set) var activity: AccountActivity?
    public private(set) var updatedAt: Date?
    public private(set) var trouble: LoadTrouble?
    /// Why older transactions did not come. The ones on the screen are fine.
    public private(set) var olderTrouble: LoadTrouble?
    public private(set) var isLoadingOlder = false

    private let tools: any ToolCaller
    private let cache: SecureCache
    private let clock: any Clock
    private let when: WhenText
    private var isFresh = false

    /// Another way to look at the account than all of it, newest first.
    public struct Filter: Equatable, Sendable {
        public enum Order: String, CaseIterable, Identifiable, Sendable {
            case newest, oldest, largest, smallest, name

            public var id: Self { self }
            public var title: String {
                switch self {
                case .newest: say("Newest first")
                case .oldest: say("Oldest first")
                case .largest: say("Largest first")
                case .smallest: say("Smallest first")
                case .name: say("Description")
                }
            }
        }

        public var words = ""
        public var state: FindModel.State?
        public var from: Date?
        public var to: Date?
        /// Also what is in the accounts inside.
        public var hasInside = false
        public var order = Order.newest

        public init() {}
    }

    public var filter = Filter()
    /// What fits the filter. Nil while nothing is filtered.
    public private(set) var found: [ActivityDay]?
    public private(set) var isLooking = false
    /// There is more than is shown.
    public private(set) var hasMoreFound = false
    private static let most = 500

    /// Everything that the answer depends on.
    public struct Question: Equatable, Sendable {
        let filter: Filter
        let changes: Int
    }

    public func question(after changes: Int) -> Question { Question(filter: filter, changes: changes) }
    public var isFiltered: Bool { filter != Filter() }
    public var today: Date { clock.now() }

    public func look(_ accounts: [Overview.Account]) async {
        guard isFiltered else { return (found, isLooking, hasMoreFound) = (nil, false, false) }
        let asked = filter, words = asked.words.trimmingCharacters(in: .whitespacesAndNewlines)
        isLooking = true
        defer { if asked == filter { isLooking = false } }
        var own: Set<Guid> = [account.id]
        // Children come after their parents.
        if asked.hasInside { for one in accounts { if let parent = one.parentId, own.contains(parent) { own.insert(one.id) } } }
        do {
            let reply = try await tools.call(SearchTransactions(
                query: words.isEmpty ? nil : words, accountId: account.id, includeSubaccounts: asked.hasInside, from: asked.from.map(when.dayOf), to: asked.to.map(when.dayOf),
                reconcileState: asked.state?.rawValue, limit: 20_000))
            guard asked == filter else { return }
            let currency = account.currency, now = clock.now(), isTurned = activity?.creditNormal ?? account.creditNormal
            var rows: [(row: ActivityRow, size: Int64)] = []
            for one in reply.transactions {
                for side in one.splits where own.contains(side.accountGuid) {
                    if let state = asked.state, state != .voided, side.reconcileState.rawValue != state.rawValue { continue }
                    let others = Set(one.splits.filter { $0.splitId != side.splitId }.map { $0.accountPath.split(separator: ":").last.map(String.init) ?? $0.accountPath }).sorted().joined(separator: ", ")
                    guard let split = side.splitId else { continue }
                    let amount = side.quantity ?? side.amount
                    let entry = AccountActivity.Entry(
                        transactionId: one.guid, splitId: split, date: one.date, description: one.description, amount: amount, runningBalance: amount, reconcileState: side.reconcileState,
                        hasReceipt: one.docLink?.isEmpty == false, voided: one.voided)
                    // With the accounts inside, in which one it is.
                    let place = asked.hasInside ? side.accountPath.split(separator: ":").last.map(String.init) : nil
                    let unit = accounts.first { $0.id == side.accountGuid }?.currency ?? currency
                    let detail = [asked.order == .newest || asked.order == .oldest ? nil : when.day(one.date, now: now), place, others].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
                    rows.append((.init(entry: entry, title: one.description.isEmpty ? say("No description") : one.description, detail: detail, amount: AmountText.text(amount, currency: unit, negated: isTurned, sign: .both)), Self.size(amount)))
                }
            }
            switch asked.order {
            case .newest: break
            case .oldest: rows.reverse()
            case .largest: rows = rows.enumerated().sorted { ($1.element.size, $0.offset) < ($0.element.size, $1.offset) }.map(\.element)
            case .smallest: rows = rows.enumerated().sorted { ($0.element.size, $0.offset) < ($1.element.size, $1.offset) }.map(\.element)
            case .name: rows = rows.enumerated().sorted { ($0.element.row.title.lowercased(), $0.offset) < ($1.element.row.title.lowercased(), $1.offset) }.map(\.element)
            }
            hasMoreFound = rows.count > Self.most
            let shown = rows.prefix(Self.most).map(\.row)
            var days: [ActivityDay] = []
            if asked.order == .newest || asked.order == .oldest {
                for row in shown {
                    if let last = days.last, last.id == row.entry.date { days[days.count - 1] = .init(id: last.id, title: last.title, rows: last.rows + [row]) } else {
                        days.append(.init(id: row.entry.date, title: when.day(row.entry.date, now: now), rows: [row]))
                    }
                }
            } else if let first = shown.first {
                days = [.init(id: first.entry.date, title: asked.order.title, rows: shown)]
            }
            found = days
        } catch {
            if asked == filter, let trouble = LoadTrouble(error) { (self.trouble, found) = (trouble, []) }
        }
    }

    /// In hundredths of a cent, without its sign.
    private static func size(_ amount: Amount) -> Int64 { Mils.read(amount.rawValue.replacing("-", with: ""), in: "KWD") ?? 0 }

    private var loading: Task<Void, Never>?
    /// Goes up when the list starts again. Older pages asked for before are dropped.
    private var turn = 0

    public init(
        account: Overview.Account,
        tools: any ToolCaller,
        cache: SecureCache,
        clock: any Clock,
        when: WhenText = WhenText()
    ) {
        self.account = account
        self.tools = tools
        self.cache = cache
        self.clock = clock
        self.when = when
    }

    /// A bank account, a card and the like can be compared with a statement.
    public var hasStatements: Bool {
        Self.kindsWithStatements.contains(account.type) && !account.placeholder
    }

    /// Shares too, and an account that only holds others.
    public var canReconcile: Bool { Self.kindsToReconcile.contains(account.type) && (!account.placeholder || isWithoutSubaccounts) }

    static let kindsToReconcile = kindsWithStatements + ["STOCK", "MUTUAL"]
    static let kindsWithStatements = ["BANK", "CREDIT", "CASH", "ASSET", "LIABILITY"]

    /// When the screen appears. Coming back from a transaction asks for nothing,
    /// so the list stays where it was.
    public func load() async {
        guard !isFresh else { return }
        if activity == nil, let kept = await cache.kept(AccountActivity.self, as: .activity(account: account.id)),
           activity == nil {
            activity = kept.value
            updatedAt = kept.savedAt
        }
        await refresh()
    }

    /// Pull to refresh. Asking twice waits for the same answer.
    public func refresh() async {
        if let loading { return await loading.value }
        let task = Task { await fetch() }
        loading = task
        await task.value
        loading = nil
    }

    /// After something was recorded: an answer already on its way may be older.
    public func refreshAfterChange() async {
        if let loading { await loading.value }
        await refresh()
    }

    /// Names the next older page, or nil when there is none to ask for by itself.
    /// The end of the list asks again whenever this changes.
    public var olderPage: String? {
        guard olderTrouble == nil else { return nil }
        return activity?.nextCursor.map { "\(turn)/\($0)" }
    }

    /// When the end of the list comes into view.
    public func loadOlder() async {
        guard let cursor = activity?.nextCursor, !isLoadingOlder else { return }
        isLoadingOlder = true
        olderTrouble = nil
        let turn = turn
        // Its own task: scrolling away must not break it off halfway.
        await Task { await fetchOlder(cursor, turn) }.value
    }

    /// Nil until it is known.
    public var balance: String? {
        guard let activity else { return nil }
        let isDebt = ["LIABILITY", "CREDIT", "PAYABLE"].contains(account.type)
        let direction = AmountText.direction(activity.balance, negated: activity.creditNormal)
        func text(_ sign: AmountText.Sign) -> String {
            AmountText.text(
                activity.balance, currency: activity.currency, negated: activity.creditNormal, sign: sign)
        }
        return switch direction {
        case .positive where isDebt: say("You owe \(text(.none))")
        case .negative where isDebt: say("\(text(.none)) in your favor")
        default: text(.negativeOnly)
        }
    }

    /// For an account that a bank knows of. The lowest only when money is there, and not for a debt.
    public var balances: [DateFact] {
        guard hasStatements, let activity, let known = activity.balances else { return [] }
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: activity.currency, negated: activity.creditNormal) }
        var all = [(say("Today"), known.today), (say("With all that is entered"), known.later), (say("Cleared"), known.cleared), (say("Reconciled"), known.reconciled)]
        if !activity.creditNormal { all.append((say("Lowest from today on"), known.lowest)) }
        return all.map { DateFact(label: $0.0, value: text($0.1)) }
    }

    /// The Accounts screen shows a parent with everything below it. This does not.
    public var isWithoutSubaccounts: Bool { account.total != account.balance }

    public var days: [ActivityDay] {
        guard let activity else { return [] }
        let now = clock.now()
        var days: [(Day, [ActivityRow])] = []
        for entry in activity.entries {
            let row = row(entry, in: activity)
            if days.last?.0 == entry.date {
                days[days.count - 1].1.append(row)
            } else {
                days.append((entry.date, [row]))
            }
        }
        return days.map { ActivityDay(id: $0, title: when.day($0, now: now), rows: $1) }
    }

    public var staleness: String? {
        guard let trouble, let updatedAt else { return nil }
        return say("\(trouble.short) From \(when.moment(updatedAt, now: clock.now())).")
    }

    private func row(_ entry: AccountActivity.Entry, in activity: AccountActivity) -> ActivityRow {
        let after = AmountText.text(
            entry.runningBalance, currency: activity.currency, negated: activity.creditNormal)
        let other = entry.voided ? say("Voided") : entry.counterAccount?.name ?? say("Split")
        return ActivityRow(
            entry: entry,
            title: entry.description.isEmpty ? say("No description") : entry.description,
            detail: "\(other) \u{B7} \(after)",
            amount: AmountText.text(
                entry.amount, currency: activity.currency, negated: activity.creditNormal, sign: .both)
        )
    }

    private func fetch() async {
        do {
            let fresh = try await tools.call(GetAccountActivity(accountId: account.id))
            turn += 1
            isLoadingOlder = false
            olderTrouble = nil
            activity = fresh
            updatedAt = clock.now()
            trouble = nil
            isFresh = true
            await cache.keep(fresh, as: .activity(account: account.id))
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    private func fetchOlder(_ cursor: String, _ turn: Int) async {
        do {
            let page = try await tools.call(GetAccountActivity(accountId: account.id, cursor: cursor))
            guard turn == self.turn, let shown = activity else { return }
            // Something may have been dated back since the last page.
            let known = Set(shown.entries.map(\.splitId))
            activity = AccountActivity(
                accountId: shown.accountId, currency: shown.currency, balance: shown.balance,
                creditNormal: shown.creditNormal,
                entries: shown.entries + page.entries.filter { !known.contains($0.splitId) },
                nextCursor: page.nextCursor == cursor ? nil : page.nextCursor)
            isLoadingOlder = false
        } catch {
            guard turn == self.turn else { return }
            isLoadingOlder = false
            olderTrouble = LoadTrouble(error)
        }
    }
}
