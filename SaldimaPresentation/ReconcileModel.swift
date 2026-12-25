// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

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
            let said = amount.hasPrefix("\u{2212}") ? "minus \(amount.dropFirst())" : amount
            return "\(title), \(day), \(said)"
        }
    }

    public let account: Overview.Account
    public private(set) var trouble: LoadTrouble?
    public private(set) var problem: String?
    public private(set) var isWorking = false
    public private(set) var isDone = false

    private var day: Day
    private var typed = ""
    private var known: GetReconciliation.Reply?
    private var ticked: Set<Guid> = []
    /// Nothing was ticked or taken away by hand yet.
    private var isUntouched = true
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

    // MARK: The statement

    public var pickedDate: Date {
        get { when.date(of: day) ?? clock.now() }
        set { day = when.dayOf(newValue) }
    }

    /// When it changes, it is time to load again.
    public var question: Day { day }

    /// For a card, what is owed is a positive number, as on the statement.
    public var ending: String {
        get { typed }
        set {
            typed = newValue
            tickWhatFits()
        }
    }

    public var endingTitle: String { isDebt ? "Balance owed" : "Ending balance" }
    private var isDebt: Bool { known?.creditNormal ?? account.creditNormal }

    public func load() async {
        turn += 1
        let turn = turn
        do {
            let isFirst = known == nil
            var reply = try await tools.call(GetReconciliation(accountId: account.id, through: day))
            // The bank's own file knows the day and the balance.
            if isFirst, let on = reply.bankBalanceOn, let balance = reply.bankBalance, on > reply.lastReconciled ?? Day("1900-01-01")! {
                reply = on == day ? reply : try await tools.call(GetReconciliation(accountId: account.id, through: on))
                guard turn == self.turn else { return }
                day = on
                typed = Self.turned(balance, reply.creditNormal).rawValue
            }
            guard turn == self.turn else { return }
            let ids = Set(reply.lines.map(\.splitId))
            ticked = isUntouched ? Set(reply.lines.filter(\.cleared).map(\.splitId)) : ticked.intersection(ids)
            (known, trouble) = (reply, nil)
            tickWhatFits()
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) { trouble = found }
        }
    }

    public var isKnown: Bool { known != nil }

    public var starting: String? { known.map { text($0.starting) } }

    public var lastReconciled: String? {
        known?.lastReconciled.map { "Reconciled through \(when.fullDay($0))" }
    }

    // MARK: Ticking

    public var rows: [Row] {
        guard let known else { return [] }
        return known.lines.map { line in
            Row(
                id: line.splitId, title: line.description.isEmpty ? "No description" : line.description,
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
        guard isUntouched, let known, let wanted = endingCents else { return }
        let cleared = Set(known.lines.filter(\.cleared).map(\.splitId)), all = Set(known.lines.map(\.splitId))
        ticked = [cleared, all].first { sum(of: $0) == wanted } ?? cleared
    }

    private func sum(of chosen: Set<Guid>) -> Int64? {
        guard let known, var total = Self.cents(known.starting) else { return nil }
        for line in known.lines where chosen.contains(line.splitId) { total += Self.cents(line.amount) ?? 0 }
        return total
    }

    /// As the book counts: a debt is negative.
    private var endingCents: Int64? {
        let text = typed.trimmingCharacters(in: .whitespaces)
        let isMinus = text.hasPrefix("-") || text.hasPrefix("\u{2212}")
        let digits = isMinus ? String(text.dropFirst()) : text
        let value: Int64? = !digits.isEmpty && digits.allSatisfy { "0.,".contains($0) } && digits.contains("0")
            ? 0 : NewReceiptModel.amount(from: digits).flatMap(Self.cents)
        return value.map { ($0 * (isMinus ? -1 : 1)) * (isDebt ? -1 : 1) }
    }

    /// What is still missing, or nil without a balance to compare with.
    public var difference: String? {
        guard let wanted = endingCents, let have = sum(of: ticked) else { return nil }
        return Self.amount(wanted - have).map { AmountText.text($0, currency: known?.currency ?? account.currency) }
    }

    public var isBalanced: Bool { endingCents != nil && endingCents == sum(of: ticked) }
    public var canFinish: Bool { isKnown && isBalanced && !isWorking && !isDone }

    // MARK: Saving

    public func finish() async {
        guard canFinish, let ending = endingCents.flatMap(Self.amount) else { return }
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
                finish: finish))
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else {
                "That was not saved. Please try again."
            }
            return
        }
        isDone = true
        await onDone()
    }

    private func text(_ amount: Amount) -> String {
        AmountText.text(amount, currency: known?.currency ?? account.currency, negated: isDebt)
    }

    private static func cents(_ amount: Amount) -> Int64? {
        (try? Money.parseHalfUp(amount.rawValue, fraction: 100)).map { $0.num * (100 / $0.denom) }
    }

    private static func amount(_ cents: Int64) -> Amount? {
        (try? Money(num: cents, denom: 100).formatted(fraction: 100)).flatMap(Amount.init)
    }

    private static func turned(_ amount: Amount, _ isDebt: Bool) -> Amount {
        guard isDebt, let value = cents(amount), let turned = Self.amount(-value) else { return amount }
        return turned
    }
}
