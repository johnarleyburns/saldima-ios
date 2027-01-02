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

    /// What somebody asked to see of it.
    public private(set) var choices = GetAccountActivity.Choices()
    /// Nothing that was chosen leaves entries out.
    public var isFiltered: Bool {
        var plain = choices
        (plain.order, plain.inside) = (.newest, false)
        return plain != .init()
    }

    private let tools: any ToolCaller
    private let cache: SecureCache
    private let clock: any Clock
    private let when: WhenText
    private var isFresh = false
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

    public static func title(of order: GetAccountActivity.Choices.Order) -> String {
        switch order {
        case .newest: say("Newest first")
        case .oldest: say("Oldest first")
        case .largest: say("Largest amount first")
        case .description: say("By description")
        }
    }

    public func choose(_ choices: GetAccountActivity.Choices) async {
        guard choices != self.choices else { return }
        self.choices = choices
        await refreshAfterChange()
    }

    /// For a form, where amounts are typed.
    public var filter: FindModel.Filter {
        var filter = FindModel.Filter()
        (filter.from, filter.to) = (choices.from.flatMap(when.date), choices.to.flatMap(when.date))
        (filter.least, filter.most) = (choices.least.map { AmountText.typed($0.rawValue) } ?? "", choices.most.map { AmountText.typed($0.rawValue) } ?? "")
        filter.state = choices.state.flatMap { FindModel.State(rawValue: $0) }
        return filter
    }

    public func set(_ filter: FindModel.Filter, words: String, order: GetAccountActivity.Choices.Order? = nil, inside: Bool? = nil) async {
        var new = choices
        (new.order, new.inside) = (order ?? new.order, inside ?? new.inside)
        (new.words, new.from, new.to) = (words.trimmingCharacters(in: .whitespacesAndNewlines), filter.from.map(when.dayOf), filter.to.map(when.dayOf))
        (new.least, new.most, new.state) = (FindModel.amount(filter.least), FindModel.amount(filter.most), filter.state?.rawValue)
        await choose(new)
    }

    public var today: Date { clock.now() }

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
        if case .refused(let message) = trouble { return message }
        return say("\(trouble.short) From \(when.moment(updatedAt, now: clock.now())).")
    }

    private func row(_ entry: AccountActivity.Entry, in activity: AccountActivity) -> ActivityRow {
        let after = AmountText.text(
            entry.runningBalance, currency: activity.currency, negated: activity.creditNormal)
        let other = entry.voided ? say("Voided") : entry.counterAccount?.name ?? say("Split")
        return ActivityRow(
            entry: entry,
            title: entry.description.isEmpty ? say("No description") : entry.description,
            detail: ([entry.inside, other, after] as [String?]).compactMap(\.self).joined(separator: " \u{B7} "),
            amount: AmountText.text(
                entry.amount, currency: activity.currency, negated: activity.creditNormal, sign: .both)
        )
    }

    private func fetch() async {
        do {
            let asked = choices, fresh = try await tools.call(GetAccountActivity(accountId: account.id, choices: asked == .init() ? nil : asked))
            turn += 1
            isLoadingOlder = false
            olderTrouble = nil
            activity = fresh
            updatedAt = clock.now()
            trouble = nil
            isFresh = true
            if asked == .init() { await cache.keep(fresh, as: .activity(account: account.id)) }
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    private func fetchOlder(_ cursor: String, _ turn: Int) async {
        do {
            let page = try await tools.call(GetAccountActivity(accountId: account.id, cursor: cursor, choices: choices == .init() ? nil : choices))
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
