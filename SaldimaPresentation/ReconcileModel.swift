// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Compares an account with a statement: tick what is on it until nothing is left over.
@MainActor
@Observable
public final class ReconcileModel: Identifiable {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let title: String
        public let day: String
        public let amount: String
        public let isTicked: Bool

        public var spoken: String {
            let said = AmountText.spoken(amount)
            return "\(title), \(day), \(said)"
        }
    }

    public let account: Overview.Account
    public private(set) var trouble: LoadTrouble?
    public private(set) var problem: String?
    public private(set) var isWorking = false
    public private(set) var isDone = false

    /// What a card that was just reconciled is owed.
    private(set) var due: (amount: String, day: Day)?

    private var day: Day
    private var typed = ""
    private var known: GetReconciliation.Reply?
    private var ticked: Set<Guid> = []
    /// Nothing was ticked or taken away by hand yet.
    private var isUntouched = true
    /// What was there before something was entered from here.
    private var before: Set<Guid>?
    /// What was chosen about the accounts inside.
    private var wantsInside: Bool?
    private var turn = 0
    private let tools: any ToolCaller
    private let clock: any Clock
    private let when: WhenText
    private let onDone: @MainActor () async -> Void

    public init(
        _ account: Overview.Account, tools: any ToolCaller, clock: any Clock, when: WhenText,
        onDone: @escaping @MainActor () async -> Void = {}
    ) {
        self.account = account
        self.tools = tools
        self.clock = clock
        self.when = when
        self.onDone = onDone
        day = when.dayOf(clock.now())
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    /// What is owed on the card now, for a payment.
    public var dueText: String? { due.map { AmountText.text(Amount($0.amount)!, currency: currency) } }

    // MARK: The statement

    public var pickedDate: Date {
        get { when.date(of: day) ?? clock.now() }
        set { day = when.dayOf(newValue) }
    }

    /// When it changes, it is time to load again.
    public var question: String { "\(day.rawValue) \(wantsInside.map { $0 ? "1" : "0" } ?? "")" }

    /// Some banks send one statement for an account and all that belongs to it.
    public var hasInside: Bool { known?.inside != nil }
    public var isInside: Bool {
        get { wantsInside ?? known?.inside ?? false }
        set { wantsInside = newValue }
    }

    private var isShares: Bool { account.isShares == true }

    /// For a card, what is owed is a positive number, as on the statement.
    public var ending: String {
        get { typed }
        set {
            typed = newValue
            tickWhatFits()
        }
    }

    public var endingTitle: String { isDebt ? say("Balance owed") : say("Ending balance") }
    private var isDebt: Bool { known?.creditNormal ?? account.creditNormal }

    public func load() async {
        turn += 1
        let turn = turn
        do {
            let isFirst = known == nil
            var reply = try await tools.call(GetReconciliation(accountId: account.id, through: day, inside: wantsInside))
            // The bank's own file knows the day and the balance.
            if isFirst, let on = reply.bankBalanceOn, let balance = reply.bankBalance, on > reply.lastReconciled ?? Day("1900-01-01")! {
                reply = on == day ? reply : try await tools.call(GetReconciliation(accountId: account.id, through: on, inside: wantsInside))
                guard turn == self.turn else { return }
                day = on
                typed = AmountText.typed(Self.turned(balance, reply.creditNormal).rawValue)
            }
            guard turn == self.turn else { return }
            let ids = Set(reply.lines.map(\.splitId))
            // What was entered from here belongs to the statement.
            let new = before.map(ids.subtracting) ?? []
            ticked = isUntouched ? Set(reply.lines.filter(\.cleared).map(\.splitId)) : ticked.intersection(ids).union(new)
            (known, trouble) = (reply, nil)
            tickWhatFits()
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) { trouble = found }
        }
    }

    public var isKnown: Bool { known != nil }

    public var starting: String? { known.map { text($0.starting) } }

    public var lastReconciled: String? {
        known?.lastReconciled.map { say("Reconciled through \(when.fullDay($0))") }
    }

    // MARK: Entries

    /// For a fee or interest that only the statement knows: the amount that is missing, and whether it came in.
    public var missing: (amount: String, comesIn: Bool, date: Date)? {
        guard !isShares, !account.placeholder, !isBalanced, let wanted = wantedEnding, let have = sum(of: ticked) else { return nil }
        return (Mils.typed(abs(wanted - have), in: currency), wanted > have, pickedDate)
    }

    /// Before the form for it opens, and once it is closed.
    public func startEntering() { (isUntouched, before) = (false, Set((known?.lines ?? []).map(\.splitId))) }
    public func endEntering() async {
        await load()
        before = nil
    }

    public func header(of id: Guid) -> TransactionHeader? {
        guard let line = known?.lines.first(where: { $0.splitId == id }) else { return nil }
        return TransactionHeader(
            id: line.transactionId, title: line.description.isEmpty ? say("No description") : line.description, amount: text(line.amount), date: line.date,
            currency: currency, isVoided: false, hasReceipt: false)
    }

    // MARK: Ticking

    public var rows: [Row] {
        guard let known else { return [] }
        return known.lines.map { line in
            Row(
                id: line.splitId, title: line.description.isEmpty ? say("No description") : line.description,
                day: when.shortDay(line.date, now: clock.now()), amount: text(line.amount),
                isTicked: ticked.contains(line.splitId))
        }
    }

    public func tick(_ id: Guid) {
        isUntouched = false
        ticked.formSymmetricDifference([id])
    }

    public var areAllTicked: Bool { known.map { $0.lines.allSatisfy { ticked.contains($0.splitId) } } ?? false }

    public func tickAll(_ on: Bool) {
        isUntouched = false
        ticked = on ? Set((known?.lines ?? []).map(\.splitId)) : []
    }

    /// Usually everything up to that day is on the statement, or all that the bank
    /// has confirmed. If one of them comes out right, there is nothing left to do.
    private func tickWhatFits() {
        guard isUntouched, let known, let wanted = wantedEnding else { return }
        let cleared = Set(known.lines.filter(\.cleared).map(\.splitId)), all = Set(known.lines.map(\.splitId))
        ticked = [cleared, all].first { sum(of: $0) == wanted } ?? cleared
    }

    /// There is a balance, and the ticks do not make it up yet.
    public var canSearch: Bool { !isWorking && !isBalanced && wantedEnding != nil && known?.lines.isEmpty == false }

    /// GnuCash's "Auto-clear": looks among what is not ticked for the entries that are missing.
    public func searchTicks() async {
        guard canSearch, let known, let wanted = wantedEnding else { return }
        let sure = ticked, open = known.lines.filter { !sure.contains($0.splitId) }
        guard let have = sum(of: sure) else { return }
        let amounts = open.map { count($0.amount) ?? 0 }, turn = turn
        (isWorking, problem) = (true, nil)
        let answer = await Task.detached { AutoClear.find(amounts, sum: wanted - have) }.value
        isWorking = false
        guard turn == self.turn else { return }
        switch answer {
        case .only(let places):
            isUntouched = false
            ticked = sure.union(places.map { open[$0].splitId })
        case .none: problem = say("No combination of these entries adds up to that balance.")
        case .several: problem = say("More than one combination adds up to that balance, so please tick them yourself.")
        case .tooMany: problem = say("There are too many entries to try every combination. Tick those that you know, or choose an earlier day.")
        }
    }

    private func sum(of chosen: Set<Guid>) -> Int64? {
        guard let known, var total = count(known.starting) else { return nil }
        for line in known.lines where chosen.contains(line.splitId) { total += count(line.amount) ?? 0 }
        return total
    }

    /// As the book counts: a debt is negative.
    private var wantedEnding: Int64? { read(typed).map { isDebt ? -$0 : $0 } }
    public var currency: String { known?.currency ?? account.currency }

    /// What is still missing, or nil without a balance to compare with.
    public var difference: String? {
        guard let wanted = wantedEnding, let have = sum(of: ticked) else { return nil }
        return amount(wanted - have).map { AmountText.text($0, currency: currency) }
    }

    public var isBalanced: Bool { wantedEnding != nil && wantedEnding == sum(of: ticked) }
    public var canFinish: Bool { isKnown && isBalanced && !isWorking && !isDone }

    // MARK: Saving

    public func finish() async {
        guard canFinish, let ending = wantedEnding.flatMap(amount) else { return }
        await send(ending, finish: true)
    }

    /// Keeps the ticks. Another day, they are there again.
    public func keepForLater() async {
        guard isKnown, !isWorking else { return }
        await send(nil, finish: false)
    }

    private func send(_ ending: Amount?, finish: Bool) async {
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            _ = try await tools.call(Reconcile(
                accountId: account.id, through: day, ending: ending, splitIds: ticked.sorted { $0.rawValue < $1.rawValue },
                finish: finish, inside: known?.inside == nil ? nil : isInside))
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else {
                say("That was not saved. Please try again.")
            }
            return
        }
        if finish, account.type == "CREDIT", let owed = wantedEnding.map({ -$0 }), owed > 0 { due = amount(owed).map { ($0.rawValue, day) } }
        isDone = true
        await onDone()
    }

    // Shares are counted in ten thousandths.

    private func count(_ amount: Amount) -> Int64? {
        guard isShares else { return Mils.of(amount) }
        guard let shares = try? Money.parseHalfUp(amount.rawValue, fraction: 10_000) else { return nil }
        let (count, overflow) = shares.num.multipliedReportingOverflow(by: 10_000 / shares.denom)
        return overflow ? nil : count
    }

    private func read(_ text: String) -> Int64? {
        guard isShares else { return Mils.read(text, in: currency) }
        return Amount(AmountText.plain(text.trimmingCharacters(in: .whitespaces))).flatMap(count)
    }

    private func amount(_ count: Int64) -> Amount? {
        guard isShares else { return Mils.amount(count) }
        return (try? Money(num: count, denom: 10_000).formatted(fraction: 10_000)).flatMap(Amount.init)
    }

    private func text(_ amount: Amount) -> String {
        AmountText.text(amount, currency: currency, negated: isDebt)
    }

    private static func turned(_ amount: Amount, _ isDebt: Bool) -> Amount {
        guard isDebt, let value = Mils.of(amount), let turned = Mils.amount(-value) else { return amount }
        return turned
    }
}
