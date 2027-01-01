// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// What other currencies and shares are worth.
extension LocalBook {
    func listPrices() async throws -> ListPrices.Reply {
        let store = try opened().store, units = try await store.unitsInUse(), known = try await store.prices()
        guard units.count > 1 || !known.isEmpty else { return .init(units: [], prices: []) }
        let named = units.map { ($0.ref, UnitCard(space: $0.ref.space, code: $0.ref.id, name: $0.name)) }
        // Some prices are of what no account is kept in.
        let used = Set(units.map(\.ref)), others = Set(known.flatMap { [$0.commodity.now, $0.currency.now] }).subtracting(used).sorted { ($0.space, $0.id) < ($1.space, $1.id) }
        let cards = Dictionary(named + others.map { ($0, UnitCard(space: $0.space, code: $0.id)) }, uniquingKeysWith: { one, _ in one })
        let order = units.map(\.ref) + others
        let prices = known.compactMap { price -> PriceCard? in
            guard let day = Day(price.date), let unit = cards[price.commodity.now], let currency = cards[price.currency.now] else { return nil }
            return PriceCard(id: price.guid, unit: unit, currency: currency, day: day, value: Self.decimals(price.value))
        }
        return .init(units: order.compactMap { cards[$0] }, prices: prices.sorted { ($1.day, $0.unit.code, $0.id.rawValue) < ($0.day, $1.unit.code, $1.id.rawValue) },
            hasTrading: try await store.usesTradingAccounts())
    }

    func rate(_ call: GetRate) async throws -> GetRate.Reply {
        let found = try await opened().store.rate(of: call.from, in: call.to, on: call.day.rawValue)
        return .init(num: found?.num, denom: found?.denom)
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

    func listQuotes() async throws -> ListQuotes.Reply {
        let store = try opened().store
        return .init(currency: try await currency(of: store), units: try await store.quotedUnits().map {
            .init(unit: UnitCard(space: $0.ref.space, code: $0.ref.id, name: $0.name), isOn: $0.isOn, isHeld: $0.isHeld, latest: $0.latest.flatMap { Day($0) })
        })
    }

    func setQuoted(_ call: SetQuoted) async throws -> SetQuoted.Reply {
        let store = try opened().store
        try await saving { try await store.setQuoted(CommodityRef(space: call.unit.space, id: call.unit.code), call.isOn) }
        return .init()
    }

    func saveQuotes(_ call: SaveQuotes) async throws -> SaveQuotes.Reply {
        let store = try opened().store, ids = ids
        let quotes = try call.quotes.map { quote in
            guard let value = try? Money.parseExact(quote.value), value.num > 0 else { throw Self.invalid(say("Enter a price above zero.")) }
            return Quote(
                unit: CommodityRef(space: quote.unit.space, id: quote.unit.code), currency: CommodityRef(space: "CURRENCY", id: quote.currency), day: quote.day.rawValue, value: value)
        }
        return .init(count: try await saving { try await store.saveQuotes(quotes, ids: ids) })
    }

    func deleteOldPrices(_ call: DeleteOldPrices) async throws -> DeleteOldPrices.Reply {
        let store = try opened().store
        let old = OldPrices(to: call.to.rawValue, unit: call.unit.map { .init(space: $0.space, id: $0.code) }, keep: .init(rawValue: call.keep.rawValue) ?? .none, alsoTyped: call.alsoTyped)
        return .init(count: call.isTrial ? try await store.count(old) : try await saving { try await store.delete(old) })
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
