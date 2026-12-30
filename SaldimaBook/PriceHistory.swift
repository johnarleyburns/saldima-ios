// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What one of a unit was worth from day to day.
public struct PricePoint: Equatable, Sendable {
    public let day: String
    public let price: Money
}

public enum PriceHistorySource: String, CaseIterable, Sendable {
    /// What shares were bought and sold for.
    case paid
    /// The mean of everything that was bought and sold up to then.
    case mean
    /// The prices in the book.
    case list
}

extension BookStore {
    /// The oldest first. Only shares are looked at in the transactions, as GnuCash has it.
    /// A price that is only listed the other way around counts here too.
    public func priceHistory(of unit: CommodityRef, in currency: CommodityRef, from: String, to: String, _ source: PriceHistorySource) throws -> [PricePoint] {
        guard let document else { throw BookStoreError.cannotOpen }
        func money(_ rate: Rate?) -> Money? {
            // As fine as anybody wants to see it.
            guard let rate else { return nil }
            let (top, isTooHigh) = rate.num.multipliedReportingOverflow(by: 1_000_000)
            guard !isTooHigh, let num = Int64(exactly: (top + rate.denom / 2) / rate.denom), num > 0 else { return nil }
            return try? Money(num: num, denom: 1_000_000).normalized()
        }
        guard source != .list else {
            var straight: [PricePoint] = [], turned: [PricePoint] = []
            for price in try prices() {
                let day = String(price.date.prefix(10)), (one, other) = (price.commodity.today, price.currency.today)
                guard day >= from, day <= to, let rate = Rate(price.value) else { continue }
                if one == unit, other == currency, let value = money(rate) { straight.append(.init(day: day, price: value)) }
                if one == currency, other == unit, let value = money(rate.inverse) { turned.append(.init(day: day, price: value)) }
            }
            return (straight.isEmpty ? turned : straight).sorted { $0.day < $1.day }
        }
        guard let units = document.foreignUnits() else { return [] }
        var types: [Guid: String] = [:]
        func visit(_ accounts: [Account]) {
            for account in accounts {
                types[account.guid] = account.accountType
                visit(account.children)
            }
        }
        visit(try accounts())
        var points: [PricePoint] = [], (cost, count): (Int128, Int128) = (0, 0)
        let fine: Int128 = 100_000_000
        for transaction in try transactions().filter({ !$0.voided && $0.date.prefix(10) <= to }).reversed().sorted(by: { $0.date.prefix(10) < $1.date.prefix(10) }) {
            guard (units.currencies[transaction.guid] ?? units.base) == currency else { continue }
            let day = String(transaction.date.prefix(10))
            for split in transaction.splits where units.units[split.accountGuid] == unit && ["STOCK", "MUTUAL"].contains(types[split.accountGuid]) {
                let quantity = split.quantity ?? split.value
                guard day >= from, split.value.num != 0, quantity.num != 0 else { continue }
                let (value, moved) = (Int128(split.value.num.magnitude) * fine / Int128(split.value.denom), Int128(quantity.num.magnitude) * fine / Int128(quantity.denom))
                (cost, count) = (cost + value, count + moved)
                if let price = money(source == .paid ? Rate(value, moved) : Rate(cost, count)) { points.append(.init(day: day, price: price)) }
            }
        }
        return points
    }
}
