// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Checks a book, says what is wrong, and mends it when that is wanted. Then it says what only looks wrong.
@MainActor
@Observable
public final class BookCheckModel {
    public struct Group: Identifiable, Sendable {
        public let kind: AuditBook.Kind
        public let findings: [AuditBook.Finding]
        public var id: String { kind.rawValue }
        public var title: String { BookCheckModel.title(of: kind) }
        public var explanation: String? { BookCheckModel.explanation(of: kind) }
    }

    public private(set) var isWorking = false
    /// What was found and can be mended.
    public private(set) var found: [String] = []
    /// What came of it.
    public private(set) var notice: String?
    private var findings: [AuditBook.Finding] = []
    /// It was looked through at least once.
    public private(set) var isAudited = false
    public var showsFine = false
    private let tools: any ToolCaller
    private let overview: OverviewModel?
    private let when: WhenText
    private let changed: @MainActor () async -> Void

    init(tools: any ToolCaller, overview: OverviewModel? = nil, when: WhenText = WhenText(), changed: @escaping @MainActor () async -> Void) {
        (self.tools, self.overview, self.when, self.changed) = (tools, overview, when, changed)
    }

    /// Both at once, when the page opens and whenever something may have changed.
    public func load() async {
        await check()
        await audit()
    }

    // MARK: Faults

    public func check() async {
        guard let reply = await ask(repairs: false) else { return }
        found = [
            (reply.unbalanced, say("Do not add up")), (reply.lost, say("Without a known account")), (reply.uneven, say("Two amounts in one currency")), (reply.empty, say("Empty")),
            (reply.idle, say("Nothing left in Imbalance")),
        ].filter { $0.0 > 0 }.map { "\($0.1): \($0.0)" }
        if found.isEmpty { notice = say("Everything in this book adds up.") }
    }

    public func repair() async {
        found = []
        guard await ask(repairs: true) != nil else { return }
        notice = say("The book is repaired.")
        await changed()
        await audit()
    }

    private func ask(repairs: Bool) async -> CheckBook.Reply? {
        await work { try await self.tools.call(CheckBook(repairs: repairs)) }
    }

    private func work<Value: Sendable>(keepsNotice: Bool = false, _ body: () async throws -> Value) async -> Value? {
        guard !isWorking else { return nil }
        isWorking = true
        if !keepsNotice { notice = nil }
        defer { isWorking = false }
        do {
            return try await body()
        } catch {
            notice = if case .refused(let message) = LoadTrouble(error) { message } else { say("The book could not be read. Please try again.") }
            return nil
        }
    }

    // MARK: What looks wrong

    public var groups: [Group] {
        let shown = findings.filter { $0.isFine == showsFine }
        return AuditBook.Kind.allCases.compactMap { kind in
            let some = shown.filter { $0.kind == kind }
            return some.isEmpty ? nil : Group(kind: kind, findings: some)
        }
    }

    public var countFine: Int { findings.count(where: \.isFine) }

    private func audit() async {
        guard let reply = await work(keepsNotice: true, { try await self.tools.call(AuditBook()) }) else { return }
        (findings, isAudited) = (reply.findings, true)
        if countFine == 0 { showsFine = false }
    }

    public func setFine(_ finding: AuditBook.Finding, _ isFine: Bool) async {
        guard await work(keepsNotice: true, { try await self.tools.call(SetFine(findingId: finding.id, isFine: isFine)) }) != nil, let place = findings.firstIndex(where: { $0.id == finding.id }) else { return }
        findings[place].isFine = isFine
        if countFine == 0 { showsFine = false }
    }

    /// Of those, each that the book itself knows a place for.
    public func moves(in group: Group) -> [ProposedMove] {
        group.findings.compactMap { one in
            guard let entry = one.transactionId, let side = one.splitId, let from = one.accountId.flatMap(name), let to = one.betterId.flatMap(name), let better = one.betterId else { return nil }
            return ProposedMove(move: .init(transactionId: entry, splitId: side, accountId: better), text: one.words, amount: amount(one.amount, one.currency) ?? "", from: from, to: to)
        }
    }

    public func make(_ moves: [ProposedMove]) async {
        guard !moves.isEmpty, await work(keepsNotice: true, { try await self.tools.call(MoveSides(moves: moves.map(\.move))) }) != nil else { return }
        await changed()
        await audit()
    }

    // MARK: Words

    private func name(_ id: Guid) -> String? { overview?.account(id)?.name }
    private func amount(_ amount: Amount?, _ currency: String) -> String? { amount.map { AmountText.text($0, currency: currency) } }

    public func title(of finding: AuditBook.Finding) -> String {
        finding.words.isEmpty ? finding.accountId.flatMap(name) ?? say("No description") : finding.words
    }

    public func amount(of finding: AuditBook.Finding) -> String { amount(finding.amount ?? finding.usual, finding.currency) ?? "" }

    public func detail(of finding: AuditBook.Finding) -> String {
        let day = finding.day.map { finding.kind == .missing ? when.month(of: $0) : when.fullDay($0) }
        let account = finding.accountId.flatMap(name)
        switch finding.kind {
        case .unplaced, .misplaced,
             .personal where finding.count == 1:
            let to = finding.betterId.flatMap(name)
            return [day, to.flatMap { to in account.map { "\($0) \u{2192} \(to)" } } ?? account].compactMap(\.self).joined(separator: " \u{00B7} ")
        case .unusual: return [day, account, amount(finding.usual, finding.currency).map { say("Usually \($0)") }].compactMap(\.self).joined(separator: " \u{00B7} ")
        case .personal: return [say("\(count: finding.count) transactions"), account].compactMap(\.self).joined(separator: " \u{00B7} ")
        case .notReconciled: return day.map { say("Last on \($0)") } ?? say("Never")
        case .belowZero: return ""
        default: return [day, account].compactMap(\.self).joined(separator: " \u{00B7} ")
        }
    }

    /// Where a tap leads.
    public func header(of finding: AuditBook.Finding) -> TransactionHeader? {
        guard let id = finding.transactionId, let day = finding.day else { return nil }
        return TransactionHeader(id: id, title: title(of: finding), amount: amount(of: finding), date: day, currency: finding.currency, isVoided: false, hasReceipt: false)
    }

    nonisolated static func title(of kind: AuditBook.Kind) -> String {
        switch kind {
        case .unplaced: say("Without a category")
        case .belowZero: say("Below zero")
        case .twice: say("Perhaps entered twice")
        case .missing: say("Perhaps missing")
        case .misplaced: say("Perhaps in the wrong category")
        case .personal: say("Perhaps private")
        case .unusual: say("Much more than usual")
        case .future: say("Far in the future")
        case .leftOver: say("Not on any statement")
        case .notReconciled: say("Not reconciled for a while")
        case .overdue: say("Overdue for more than a month")
        }
    }

    nonisolated static func explanation(of kind: AuditBook.Kind) -> String? {
        switch kind {
        case .unplaced: say("These lie in Imbalance or Orphan. Each needs a category.")
        case .belowZero: say("There cannot be less than nothing in cash, and rarely at a bank. Something may be missing, or there twice.")
        case .twice: say("The same name and amount within three days, and the bank has not confirmed both.")
        case .missing: say("They come every month, but not in this one.")
        case .misplaced: say("The others of the same name are nearly always somewhere else.")
        case .personal: say("A business should not pay for private things. Move them to what you took out, or say that they are fine.")
        case .leftOver: say("Older than your last reconciliation, and never confirmed by the bank.")
        case .notReconciled: say("Hold these accounts against their statements. That finds what nothing else does.")
        // The title says it all.
        case .unusual, .future, .overdue: nil
        }
    }
}

/// An entry that could be in a better category. Only a person makes the change.
public struct ProposedMove: Equatable, Identifiable, Sendable {
    public let move: MoveSides.Move
    public let text: String
    public let amount: String
    public let from: String
    public let to: String

    public var id: MoveSides.Move { move }
}
