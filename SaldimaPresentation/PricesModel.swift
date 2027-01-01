// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The prices of other currencies and of shares.
@MainActor
@Observable
public final class PricesModel {
    public struct Section: Equatable, Identifiable, Sendable {
        public let title: String
        public let prices: [PriceCard]
        public var id: String { title }
    }

    /// One that is being typed.
    public struct Draft: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let isNew: Bool
        public var unit: UnitCard
        public var currency: UnitCard
        public var date: Date
        /// As typed.
        public var value: String
    }

    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?
    private var reply: ListPrices.Reply?
    private let tools: any ToolCaller
    private let clock: any Clock
    private let ids: any IDGenerator
    private let when: WhenText
    private let changed: @MainActor () async -> Void

    public init(tools: any ToolCaller, clock: any Clock, ids: any IDGenerator, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (self.tools, self.clock, self.ids, self.when, self.changed) = (tools, clock, ids, when, changed)
    }

    public var isKnown: Bool { reply != nil }
    /// The book has other currencies, shares or prices.
    public var isUsed: Bool { reply?.units.isEmpty == false }
    public var units: [UnitCard] { reply?.units ?? [] }
    public var currencies: [UnitCard] { units.filter(\.isCurrency) }

    public func load() async {
        do {
            (reply, trouble) = (try await tools.call(ListPrices()), nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: What it says

    /// "Euro (EUR)", in the phone's language.
    public func name(of unit: UnitCard) -> String {
        let name = unit.isCurrency ? when.locale.localizedString(forCurrencyCode: unit.code) ?? "" : unit.name
        return name.isEmpty || name == unit.code ? unit.code : "\(name) (\(unit.code))"
    }

    public var sections: [Section] {
        units.compactMap { unit in
            let prices = reply?.prices.filter { $0.unit == unit } ?? []
            return prices.isEmpty ? nil : Section(title: name(of: unit), prices: prices)
        }
    }

    public func day(of price: PriceCard) -> String { when.fullDay(price.day) }
    /// "1.1825 USD". The sign of a currency would hide some decimals.
    public func text(_ price: PriceCard) -> String { AmountText.typed(price.value) + " " + price.currency.code }

    // MARK: Changes

    /// For the first unit that is not the book's own currency.
    public func newPrice() -> Draft? {
        guard let own = units.first, let other = units.first(where: { $0 != own }) else { return nil }
        return Draft(id: ids.guid(), isNew: true, unit: other, currency: own, date: clock.now(), value: "")
    }

    public func draft(of price: PriceCard) -> Draft {
        Draft(id: price.id, isNew: false, unit: price.unit, currency: price.currency, date: when.date(of: price.day) ?? clock.now(), value: AmountText.typed(price.value))
    }

    public func save(_ draft: Draft) async -> Bool {
        let price = PriceCard(id: draft.id, unit: draft.unit, currency: draft.currency, day: when.dayOf(draft.date), value: AmountText.plain(draft.value))
        return await run { _ = try await $0.call(SavePrice(price)) }
    }

    public var hasTrading: Bool { reply?.hasTrading == true }

    public func setTrading(_ isOn: Bool) async { _ = await run { _ = try await $0.call(SetTrading(isOn)) } }

    /// Which old ones are to go.
    public struct Old: Equatable, Sendable {
        public var to: Date
        public var unit: UnitCard?
        public var keep = DeleteOldPrices.Keep.none
        public var alsoTyped = false
    }

    /// Up to the end of last year.
    public func newOld() -> Old {
        let year = Int(when.dayOf(clock.now()).rawValue.prefix(4)) ?? 2027
        return Old(to: Day("\(year - 1)-12-31").flatMap(when.date) ?? clock.now())
    }

    /// How many would go. Nil when nobody knows.
    public func count(_ old: Old) async -> Int? { try? await tools.call(call(old, isTrial: true)).count }
    public func delete(_ old: Old) async -> Bool {
        let call = call(old, isTrial: false)
        return await run { _ = try await $0.call(call) }
    }

    private func call(_ old: Old, isTrial: Bool) -> DeleteOldPrices {
        DeleteOldPrices(to: when.dayOf(old.to), unit: old.unit, keep: old.keep, alsoTyped: old.alsoTyped, isTrial: isTrial)
    }

    public func delete(_ id: Guid) async -> Bool { await run { _ = try await $0.call(DeletePrice(id)) } }

    private func run(_ work: (any ToolCaller) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await work(tools)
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
