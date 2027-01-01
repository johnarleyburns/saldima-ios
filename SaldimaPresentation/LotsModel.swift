// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaClient
import SaldimaCore

/// The lots of one account: to look at, to name, and to put entries into.
@MainActor
@Observable
public final class LotsModel {
    /// One that is being typed.
    public struct Draft: Equatable, Identifiable, Sendable {
        /// Nil for a new one.
        public let lot: Guid?
        public var title = ""
        public var notes = ""
        public var id: String { lot?.rawValue ?? "" }
    }

    public let account: Overview.Account
    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?
    private var reply: GetLots.Reply?
    private let tools: any ToolCaller
    private let when: WhenText
    private let changed: @MainActor () async -> Void

    init(_ account: Overview.Account, tools: any ToolCaller, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (self.account, self.tools, self.when, self.changed) = (account, tools, when, changed)
    }

    /// Where lots are of any use: shares, and what customers and vendors owe.
    public static func fits(_ account: Overview.Account) -> Bool { ["STOCK", "MUTUAL", "RECEIVABLE", "PAYABLE"].contains(account.type) }

    public var isKnown: Bool { reply != nil }
    /// What something is left of comes first.
    public var open: [GetLots.Lot] { reply?.lots.filter { !$0.isClosed } ?? [] }
    public var closed: [GetLots.Lot] { reply?.lots.filter(\.isClosed) ?? [] }
    public var loose: [GetLots.Side] { reply?.loose ?? [] }
    public func lot(_ id: Guid) -> GetLots.Lot? { reply?.lots.first { $0.id == id } }
    /// Where an entry can go to.
    public var targets: [GetLots.Lot] { reply?.lots.filter { !$0.isOfBusiness } ?? [] }

    public func title(of lot: GetLots.Lot) -> String { lot.title.isEmpty ? say("Lot") : lot.title }
    public func text(_ amount: String) -> String {
        guard let currency = reply?.currency, let money = Amount(amount) else { return AmountText.typed(amount) }
        return AmountText.text(money, currency: currency)
    }

    public func day(of side: GetLots.Side) -> String { when.fullDay(side.day) }

    public func load() async {
        do {
            (reply, trouble) = (try await tools.call(GetLots(account.id)), nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    public func newDraft() -> Draft { Draft(lot: nil, title: say("Lot") + " \((reply?.lots.count ?? 0) + 1)") }
    public func draft(of lot: GetLots.Lot) -> Draft { Draft(lot: lot.id, title: lot.title, notes: lot.notes) }

    public func save(_ draft: Draft) async -> Bool { await run { _ = try await $0.call(SaveLot(in: $1, id: draft.lot, title: draft.title, notes: draft.notes)) } }
    public func delete(_ lot: Guid) async -> Bool { await run { _ = try await $0.call(DeleteLot(lot, in: $1)) } }
    public func put(_ side: Guid, into lot: Guid?) async -> Bool { await run { _ = try await $0.call(PutIntoLot(side, in: $1, lot: lot)) } }

    private func run(_ work: (any ToolCaller, Guid) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await work(tools, account.id)
            problem = nil
            await load()
            await changed()
            return true
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return false
        }
    }
}
