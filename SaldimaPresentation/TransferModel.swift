// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// A transfer through a German bank: written, looked at once more, and sent.
@MainActor
@Observable
public final class TransferModel {
    public struct Past: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let payee: String
        /// "Jun 16 · Invoice 7"
        public let detail: String
        public let amount: String
        public let isCertain: Bool
    }

    public enum Step: Equatable, Sendable {
        case writing, looking
        case sent(isInBook: Bool)
        /// Nobody knows whether the bank has it.
        case uncertain
    }

    public var source: Guid?
    public var payee = ""
    public var iban = ""
    public var amount = ""
    public var text = ""
    public private(set) var category: Guid?
    public private(set) var step = Step.writing
    public private(set) var isWorking = false
    public private(set) var problem: String?
    public private(set) var trouble: LoadTrouble?
    private var reply: ListTransfers.Reply?
    /// One for each transfer, so that the same one never goes twice.
    private var id: Guid
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let ids: any IDGenerator
    private let when: WhenText
    private let changed: @MainActor () async -> Void

    init(tools: any ToolCaller, overview: OverviewModel, clock: any Clock, ids: any IDGenerator, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (self.tools, self.overview, self.clock, self.ids, self.when, self.changed) = (tools, overview, clock, ids, when, changed)
        id = ids.guid()
    }

    public nonisolated static var unsure: String { say("It is not certain whether the bank carried it out. Look in your online banking before you send it again.") }

    public var isKnown: Bool { reply != nil }
    public var sources: [ListTransfers.Source] { reply?.sources ?? [] }
    public var from: ListTransfers.Source? { sources.first { $0.id == source } }

    public func load() async {
        do {
            show(try await tools.call(ListTransfers()))
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    private func show(_ found: ListTransfers.Reply) {
        (reply, trouble) = (found, nil)
        if from == nil { source = found.sources.first?.id }
    }

    // MARK: Before

    /// Everybody once, and every transfer whose end nobody saw.
    public var past: [Past] {
        var known: Set<String> = []
        return (reply?.sent ?? []).filter { known.insert($0.iban + $0.payee).inserted || !$0.isCertain }.map { one in
            Past(
                id: one.id, payee: one.payee, detail: [when.fullDay(when.dayOf(one.at.date)), one.text].filter { !$0.isEmpty }.joined(separator: " \u{B7} "),
                amount: AmountText.text(one.amount, currency: "EUR"), isCertain: one.isCertain)
        }
    }

    /// Fills it in as it was. Nothing is sent by this.
    public func use(_ id: Guid) {
        guard let one = reply?.sent.first(where: { $0.id == id }) else { return }
        (payee, iban, amount, text) = (one.payee, Iban(one.iban)?.grouped ?? one.iban, AmountText.typed(one.amount.rawValue), one.text)
        category = one.categoryId.flatMap { id in overview.overview?.accounts.contains { $0.id == id } == true ? id : nil }
        problem = nil
    }

    public func forget(_ id: Guid) async {
        if let found = try? await tools.call(ForgetTransfer(id: id)) { show(found) }
    }

    // MARK: Writing

    private var account: Iban? { Iban(iban) }
    private var money: Amount? { AmountText.read(amount, in: "EUR").flatMap { AmountText.direction($0) == .positive ? $0 : nil } }

    /// Only once it is as long as one can be.
    public var ibanProblem: String? {
        iban.count { $0.isLetter || $0.isNumber } >= 15 && account == nil ? say("This account number (IBAN) is not right. Please check it.") : nil
    }

    public var canLook: Bool { !isWorking && from != nil && !payee.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && account != nil && money != nil }

    public func choices(search: String) -> CategoryList { overview.overview.map { .everything($0, except: from?.accountId, search: search) } ?? CategoryList(nothing: ()) }
    /// Only what is kept in euros can take it.
    public var canFile: Bool {
        guard let book = overview.overview, let from else { return false }
        return book.book.currency == "EUR" && (book.accounts.first { $0.id == from.accountId }?.currency ?? "EUR") == "EUR"
    }
    public func choose(_ category: Guid?) { self.category = category }
    public var categoryName: String? { category.flatMap { id in overview.overview?.accounts.first { $0.id == id }?.name } }

    public func look() {
        guard canLook else { return }
        // What the bank gets is what is looked at.
        payee = FinTSTransfer.plain(payee, 70)
        text = FinTSTransfer.plain(text, 140)
        (problem, step) = (nil, payee.isEmpty ? .writing : .looking)
    }

    // MARK: Looking

    public var amountText: String { money.map { AmountText.text($0, currency: "EUR") } ?? "" }
    public var ibanText: String { account?.grouped ?? iban }

    /// The same amount to the same account within a week.
    public var warning: String? {
        guard let account, let money, let one = reply?.sent.first(where: {
            $0.iban == account.text && $0.amount.rawValue == money.rawValue && clock.now().timeIntervalSince($0.at.date) < 7 * 86_400
        }) else { return nil }
        let words = say("You sent the same amount to this account on \(when.fullDay(when.dayOf(one.at.date))).")
        return one.isCertain ? words : words + " " + Self.unsure
    }

    public func goBack() { if step == .looking, !isWorking { step = .writing } }

    public func send() async {
        guard step == .looking, !isWorking, let from, let account, let money else { return }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            let done = try await tools.call(SendTransfer(id: id, linkId: from.id, payee: payee, iban: account.text, amount: money, text: text, categoryId: canFile ? category : nil))
            step = done.isCertain ? .sent(isInBook: done.transactionId != nil) : .uncertain
            if done.transactionId != nil { await changed() }
        } catch {
            // Nothing was sent: the book says so only when it is sure.
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { Self.unsure }
        }
        id = ids.guid()
        if let found = try? await tools.call(ListTransfers()) { show(found) }
    }

    /// An empty page for the next one.
    public func startAgain() {
        guard !isWorking else { return }
        (payee, iban, amount, text, category, problem, step) = ("", "", "", "", nil, nil, .writing)
    }
}
