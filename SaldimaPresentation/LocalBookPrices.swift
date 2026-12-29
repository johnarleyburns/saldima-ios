// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// What other currencies and shares are worth.
extension LocalBook {
    func listPrices() async throws -> ListPrices.Reply {
        let store = try opened().store, units = try await store.unitsInUse(), known = try await store.prices()
        guard units.count > 1 || !known.isEmpty else { return .init(units: [], prices: []) }
        var cards = Dictionary(units.map { ($0.ref, UnitCard(space: $0.ref.space, code: $0.ref.id, name: $0.name)) }, uniquingKeysWith: { one, _ in one })
        var order = units.map(\.ref)
        func card(_ ref: CommodityRef) -> UnitCard {
            if let known = cards[ref] { return known }
            let new = UnitCard(space: ref.space, code: ref.id)
            cards[ref] = new
            order.append(ref)
            return new
        }
        let prices = known.compactMap { price -> PriceCard? in
            guard let day = Day(price.date) else { return nil }
            return PriceCard(id: price.guid, unit: card(price.commodity.now), currency: card(price.currency.now), day: day, value: Self.decimals(price.value))
        }
        return .init(units: order.compactMap { cards[$0] }, prices: prices.sorted { ($1.day, $0.unit.code, $0.id.rawValue) < ($0.day, $1.unit.code, $1.id.rawValue) })
    }

    func savePrice(_ call: SavePrice) async throws -> SavePrice.Reply {
        let store = try opened().store, price = call.price
        guard var value = InvoiceNumber.money(price.value), value.num > 0 else { throw Self.invalid(say("Enter a price above zero.")) }
        let known = Set(try await listPrices().units), unit = CommodityRef(space: price.unit.space, id: price.unit.code)
        let currency = CommodityRef(space: price.currency.space, id: price.currency.code)
        guard price.unit != price.currency, price.currency.isCurrency, known.contains(price.unit), known.contains(price.currency) else {
            throw Self.invalid(say("Choose two different ones."))
        }
        let all = try await store.prices()
        let old = all.first { $0.guid == price.id }
        // One with more decimals than can be shown stays as it was.
        if let old, Self.decimals(old.value) == price.value { value = old.value }
        // There is one price a day. A new one for the same day takes the place of the other.
        let same = all.filter { $0.guid != price.id && $0.commodity.now == unit && $0.currency.now == currency && $0.date.prefix(10) == price.day.rawValue }
        let ids = ids
        try await saving { [value] in
            for one in same { try await store.deletePrice(one.guid) }
            if let old, old.commodity.now == unit, old.currency.now == currency {
                try await store.updatePrice(old.guid, with: PriceEditDraft(date: price.day.rawValue, type: old.type, value: value))
            } else {
                if let old { try await store.deletePrice(old.guid) }
                _ = try await store.createPrice(PriceDraft(commodity: unit, currency: currency, date: price.day.rawValue, type: "last", value: value), ids: ids)
            }
        }
        return .init()
    }

    func deletePrice(_ call: DeletePrice) async throws -> DeletePrice.Reply {
        let store = try opened().store
        guard try await store.price(call.id) != nil else { throw Self.invalid(say("This price is no longer in your book.")) }
        try await saving { try await store.deletePrice(call.id) }
        return .init()
    }

    /// "1.1825". With more than eight decimals it is rounded.
    private static func decimals(_ value: Money) -> String {
        for fraction in [Int64(100), 1_000, 10_000, 100_000, 1_000_000, 10_000_000, 100_000_000] {
            if let rounded = try? value.rounded(toFraction: fraction), fraction == 100_000_000 || rounded.normalized() == value.normalized(), let text = try? value.formatted(fraction: fraction) {
                return text
            }
        }
        return "0"
    }
}
