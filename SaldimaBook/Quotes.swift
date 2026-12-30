// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Something whose price can be looked up online, with what the book says about that.
public struct QuotedUnit: Equatable, Sendable {
    public let ref: CommodityRef
    public let name: String
    /// "Get Online Quotes" in GnuCash.
    public let isOn: Bool
    /// The book has some of it now.
    public let isHeld: Bool
    /// The day of its newest price.
    public let latest: String?
}

/// A price that somebody told us.
public struct Quote: Equatable, Sendable {
    public let unit: CommodityRef
    public let currency: CommodityRef
    public let day: String
    public let value: Money

    public init(unit: CommodityRef, currency: CommodityRef, day: String, value: Money) { (self.unit, self.currency, self.day, self.value) = (unit, currency, day, value) }
}

extension BookStore {
    /// The word that GnuCash writes for prices from its own look-ups. A file with another word loses it there.
    static let quoted = "Finance::Quote"

    /// Currencies first. The book's own currency is not among them.
    public func quotedUnits() throws -> [QuotedUnit] {
        guard let document else { throw BookStoreError.cannotOpen }
        var held: Set<CommodityRef> = []
        if let units = document.foreignUnits() {
            var sums: [Guid: Money] = [:]
            for transaction in try transactions() where !transaction.voided {
                for split in transaction.splits {
                    guard units.units[split.accountGuid] != nil, let amount = split.guid.flatMap({ units.amounts[$0] }) else { continue }
                    sums[split.accountGuid] = try Money.add(sums[split.accountGuid] ?? .zero, amount)
                }
            }
            for (account, sum) in sums where sum.num != 0 { if let unit = units.units[account] { held.insert(unit) } }
        }
        var latest: [CommodityRef: String] = [:]
        for price in try prices() {
            let day = String(price.date.prefix(10))
            for unit in [price.commodity.today, price.currency.today] { latest[unit] = max(latest[unit] ?? "", day) }
        }
        return document.unitsInUse().dropFirst().map { unit in
            // GnuCash looks up every currency that an account has.
            QuotedUnit(ref: unit.ref, name: unit.name, isOn: unit.ref.space == "CURRENCY" || document.asksForQuotes(unit.ref), isHeld: held.contains(unit.ref), latest: latest[unit.ref])
        }
    }

    public func setQuoted(_ unit: CommodityRef, _ isOn: Bool) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        document.setAsksForQuotes(unit, isOn)
        try save()
    }

    /// There is one price a day. One that was typed by hand stays, as in GnuCash. Returns how many are new.
    @discardableResult
    public func saveQuotes(_ quotes: [Quote], ids: any IDGenerator) throws -> Int {
        guard let document else { throw BookStoreError.cannotOpen }
        var count = 0
        for quote in quotes where quote.value.num > 0 && quote.unit != quote.currency {
            guard Self.isDate(quote.day) else { throw PriceError.invalidDate }
            let same = document.prices().filter { $0.commodity.today == quote.unit && $0.currency.today == quote.currency && $0.date.prefix(10) == quote.day }
            guard !same.contains(where: { $0.source == "user:price-editor" }) else { continue }
            for old in same { document.deletePrice(old.guid) }
            document.createPrice(guid: ids.guid(), commodity: quote.unit, currency: quote.currency, date: quote.day, type: "last", value: quote.value, source: Self.quoted)
            count += 1
        }
        if count > 0 { try save() }
        return count
    }
}
