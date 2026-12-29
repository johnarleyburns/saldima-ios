// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// Every rule here was found by asking GnuCash 5.16, and is held by Fixtures/answers/rates.json and currencies.json.

/// Where the worth of a unit comes from. The first three look at the prices in the book, the others at what was paid.
public enum PriceSource: String, CaseIterable, Sendable {
    /// The price nearest to the day, before it or after it.
    case nearest
    /// The last one up to the day.
    case before
    case latest
    /// What the units that are still there have cost.
    case averageCost
    /// The mean of everything that was bought or sold.
    case weighted
}

/// How much of one unit another is worth.
struct Rate: Equatable, Sendable {
    let num: Int128, denom: Int128

    /// Nil when it is nothing, or too large to count with.
    init?(_ num: Int128, _ denom: Int128) {
        guard num > 0, denom > 0 else { return nil }
        var (one, other) = (num, denom)
        while other != 0 { (one, other) = (other, one % other) }
        (self.num, self.denom) = (num / one, denom / one)
    }

    init?(_ price: Money) { self.init(Int128(price.num), Int128(price.denom)) }

    var inverse: Rate? { Rate(denom, num) }

    func times(_ other: Rate) -> Rate? {
        guard let crossed = Rate(num, other.denom), let turned = Rate(other.num, denom) else { return nil }
        let (top, isTooHigh) = crossed.num.multipliedReportingOverflow(by: turned.num), (bottom, isTooLow) = crossed.denom.multipliedReportingOverflow(by: turned.denom)
        return isTooHigh || isTooLow ? nil : Rate(top, bottom)
    }

    /// To the cent, as GnuCash does with each account before it adds them up.
    func of(_ amount: Money, coins: Int64 = 100) throws -> Money {
        guard amount.num != 0 else { return .zero }
        guard let part = Rate(Int128(amount.num.magnitude), Int128(amount.denom)), let worth = part.times(self) else { throw MoneyError.overflow }
        let (scaled, isTooHigh) = worth.num.multipliedReportingOverflow(by: Int128(coins))
        guard !isTooHigh else { throw MoneyError.overflow }
        // Half a cent goes to the even one.
        let cents = scaled / worth.denom, rest = scaled % worth.denom, gap = worth.denom - rest
        guard let rounded = Int64(exactly: rest > gap || rest == gap && cents % 2 == 1 ? cents + 1 : cents) else { throw MoneyError.overflow }
        return try Money(num: amount.num < 0 ? -rounded : rounded, denom: coins).normalized()
    }
}

/// The prices of a book, ready to be looked up.
struct Exchange: Sendable {
    private struct Quote {
        let day: Int
        let rate: Rate
    }

    /// Each price stands here in both directions.
    private var quotes: [CommodityRef: [CommodityRef: [Quote]]] = [:]

    init(_ prices: [Price]) {
        for price in prices {
            guard let day = Self.number(price.date), let rate = Rate(price.value), let inverse = rate.inverse, price.commodity != price.currency else { continue }
            let (one, other) = (price.commodity.today, price.currency.today)
            quotes[one, default: [:]][other, default: []].append(.init(day: day, rate: rate))
            quotes[other, default: [:]][one, default: []].append(.init(day: day, rate: inverse))
        }
    }

    /// Straight or the other way around, and if there is neither, by way of a third unit.
    func rate(_ unit: CommodityRef, in other: CommodityRef, on day: String, _ source: PriceSource) -> Rate? {
        guard unit != other else { return Rate(1, 1) }
        guard let day = Self.number(day), let known = quotes[unit] else { return nil }
        if let straight = known[other].flatMap({ pick($0, day, source) }) { return straight.rate }
        // The third one with the newest price goes first.
        let ways = known.compactMap { third, all in pick(all, day, source).map { (third: third, quote: $0) } }
            .sorted { ($1.quote.day, $0.third.id) < ($0.quote.day, $1.third.id) }
        for way in ways {
            guard let rest = quotes[way.third]?[other].flatMap({ pick($0, day, source) }) else { continue }
            return way.quote.rate.times(rest.rate)
        }
        return nil
    }

    /// The price itself, in this currency if there is one, or else in the one that has the newest.
    func quote(_ unit: CommodityRef, preferring currency: CommodityRef, on day: String, _ source: PriceSource) -> (value: Money, currency: CommodityRef)? {
        guard let day = Self.number(day), let known = quotes[unit] else { return nil }
        let found: (CommodityRef, Quote)? = known[currency].flatMap { pick($0, day, source) }.map { (currency, $0) }
            ?? known.compactMap { other, all in pick(all, day, source).map { (other, $0) } }.min { ($1.1.day, $0.0.id) < ($0.1.day, $1.0.id) }
        guard let found, let num = Int64(exactly: found.1.rate.num), let denom = Int64(exactly: found.1.rate.denom), let value = try? Money(num: num, denom: denom) else { return nil }
        return (value, found.0)
    }

    private func pick(_ quotes: [Quote], _ day: Int, _ source: PriceSource) -> Quote? {
        switch source {
        case .nearest:
            // Seen from the end of the day, so that of two as far away the later one is nearer.
            quotes.min { (abs($0.day - day), -$0.day) < (abs($1.day - day), -$1.day) }
        case .before: quotes.filter { $0.day <= day }.max { $0.day < $1.day }
        case .latest: quotes.max { $0.day < $1.day }
        case .averageCost, .weighted: nil
        }
    }

    /// Days since some day long ago.
    private static func number(_ day: String) -> Int? {
        let parts = day.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let isEarly = parts[1] < 3, year = isEarly ? parts[0] - 1 : parts[0], month = isEarly ? parts[1] + 12 : parts[1]
        return 365 * year + year / 4 - year / 100 + year / 400 + (153 * (month - 3) + 2) / 5 + parts[2]
    }
}

/// What is needed to say what accounts in other units are worth.
struct ForeignUnits: Sendable {
    let base: CommodityRef
    let units: [Guid: CommodityRef]
    /// Of each side in such an account, in its unit.
    let amounts: [Guid: Money]
    /// Entries that touch one of them, whose values are in the book's own currency.
    let own: Set<Guid>
    /// Sides in an account of the book's own currency, in an entry that is not: what the account got.
    let turned: [Guid: Money]
    /// Entries whose values are in another currency.
    let currencies: [Guid: CommodityRef]
    let exchange: Exchange
    /// How many of its smallest coin make one of the book's own currency.
    var coins: Int64 { Money.coins(of: base.id) }

    /// What a side of an entry is worth, at the price nearest to its day. Nil when nothing says it.
    func worth(of split: StoredSplit, in transaction: StoredTransaction) throws -> Money? {
        guard let currency = currencies[transaction.guid], split.guid.map({ turned[$0] == nil }) ?? true else { return split.value }
        return try exchange.rate(currency, in: base, on: String(transaction.date.prefix(10)), .nearest)?.of(split.value, coins: coins)
    }

    /// Nil when nothing says it.
    func rates(on day: String, _ source: PriceSource, of transactions: [StoredTransaction]) throws -> [CommodityRef: Rate] {
        let wanted = Set(units.values)
        guard source == .averageCost || source == .weighted else {
            return Dictionary(uniqueKeysWithValues: wanted.compactMap { unit in exchange.rate(unit, in: base, on: day, source).map { (unit, $0) } })
        }
        var paid: [CommodityRef: [CommodityRef: (value: Money, amount: Money)]] = [:]
        for transaction in transactions where transaction.date.prefix(10) <= day {
            guard let currency = own.contains(transaction.guid) ? base : currencies[transaction.guid] else { continue }
            for split in transaction.splits {
                guard let unit = units[split.accountGuid], unit != currency, let amount = split.guid.flatMap({ amounts[$0] }) else { continue }
                // Money that came back, or a profit that is written into the shares, changes what they have cost, but is no purchase.
                guard amount.num != 0 || source == .averageCost && split.value.num != 0 else { continue }
                let isTurned = source == .weighted && amount.num < 0, before = paid[unit]?[currency] ?? (.zero, .zero)
                paid[unit, default: [:]][currency] = (
                    try Money.add(before.value, isTurned ? split.value.negated() : split.value), try Money.add(before.amount, isTurned ? amount.negated() : amount))
            }
        }
        func rate(_ unit: CommodityRef, _ currency: CommodityRef) -> Rate? {
            guard let sums = paid[unit]?[currency], let value = Rate(sums.value), let amount = Rate(sums.amount)?.inverse else { return nil }
            return value.times(amount)
        }
        var found: [CommodityRef: Rate] = [:]
        for (unit, sums) in paid {
            // What was bought with euros has cost what the euros had cost.
            found[unit] = rate(unit, base) ?? sums.keys.sorted { $0.id < $1.id }.lazy.compactMap { currency in
                rate(unit, currency).flatMap { one in rate(currency, base).flatMap(one.times) }
            }.first
        }
        return found
    }
}

extension StoredTransaction {
    func with(splits: [StoredSplit]) -> StoredTransaction {
        .init(
            guid: guid, date: date, description: description, splits: splits, docLink: docLink, voided: voided, voidReason: voidReason, voidTime: voidTime,
            simplefinId: simplefinId, lots: lots)
    }
}

extension StoredSplit {
    func with(value: Money) -> StoredSplit {
        .init(
            accountGuid: accountGuid, value: value, guid: guid, memo: memo, reconcileState: reconcileState, reconcileDate: reconcileDate,
            voidFormerValue: voidFormerValue, quantity: quantity)
    }
}

extension BookStore {
    /// What one unit of a currency was worth in another, at the price nearest to the day.
    public func rate(of code: String, in other: String, on day: String) throws -> Money? {
        let found = Exchange(try prices()).rate(CommodityRef(space: "CURRENCY", id: code), in: CommodityRef(space: "CURRENCY", id: other), on: day, .nearest)
        guard let found, let num = Int64(exactly: found.num), let denom = Int64(exactly: found.denom) else { return nil }
        return try Money(num: num, denom: denom)
    }
}

/// Turns amounts of one currency into another, at the price nearest to a day.
public struct CurrencyTable: Sendable {
    private let exchange: Exchange

    /// Nil when the book has no price that says it.
    public func worth(of amount: Money, in code: String, as other: String, on day: String) throws -> Money? {
        try exchange.rate(CommodityRef(space: "CURRENCY", id: code), in: CommodityRef(space: "CURRENCY", id: other), on: day, .nearest)?
            .of(amount, coins: Money.coins(of: other))
    }

    init(_ prices: [Price]) { exchange = Exchange(prices) }
}

extension BookStore {
    public func currencyTable() throws -> CurrencyTable { CurrencyTable(try prices()) }
}
