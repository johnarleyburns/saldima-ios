// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// Every rule here was found by asking GnuCash 5.16, and is held by Fixtures/answers/portfolios.json.

public struct PortfolioOptions: Equatable, Sendable {
    /// Which shares are sold first, and so what they had cost.
    public enum Basis: String, CaseIterable, Sendable { case average, firstIn, lastIn }
    /// What a broker takes is a part of the cost, takes from the gain at once, or is not looked at.
    public enum Fees: String, CaseIterable, Sendable { case inBasis, inGain, leftOut }

    /// Nil for all of them.
    public var accounts: Set<Guid>?
    public var basis = Basis.average
    public var fees = Fees.inBasis
    /// One of those that look at the prices in the book.
    public var prices = PriceSource.nearest
    /// Otherwise what was paid last is the price, also when the book has others.
    public var prefersList = true
    public var showsEmpty = false

    public init() {}
}

/// What became of the money that was put into shares.
public struct Portfolio: Equatable, Sendable {
    public struct Sums: Equatable, Sendable {
        public internal(set) var basis = Money.zero, value = Money.zero, moneyIn = Money.zero, moneyOut = Money.zero
        public internal(set) var realized = Money.zero, unrealized = Money.zero, income = Money.zero, fees = Money.zero
        public internal(set) var gain = Money.zero, back = Money.zero

        /// Percent of the money that was put in, in hundredths. Nil without any.
        public var rateOfGain: Int? { rate(gain) }
        public var rateOfReturn: Int? { rate(back) }

        private func rate(_ part: Money) -> Int? {
            guard moneyIn.num > 0 else { return nil }
            let top = Int128(part.num.magnitude) * Int128(moneyIn.denom) * 10_000, bottom = Int128(part.denom) * Int128(moneyIn.num)
            let whole = top / bottom, rest = top % bottom, count = Int(clamping: rest * 2 >= bottom ? whole + 1 : whole)
            return part.num < 0 ? -count : count
        }

        mutating func add(_ other: Sums) throws {
            for path in [\Sums.basis, \.value, \.moneyIn, \.moneyOut, \.realized, \.unrealized, \.income, \.fees, \.gain, \.back] {
                self[keyPath: path] = try Money.add(self[keyPath: path], other[keyPath: path])
            }
        }
    }

    public struct Row: Equatable, Sendable {
        public let account: Guid
        public let name: String
        public let shares: Money
        /// In the currency that it is quoted in. Nil when nothing says it, and then the shares are worth nothing here.
        public let price: Money?
        public let currency: String
        public let sums: Sums
    }

    public let rows: [Row]
    public let total: Sums
    /// Everything that is still there has a price.
    public let isComplete: Bool
}

/// Money in hundred-millionths, and shares, too. Exact enough that a cent never depends on it.
private let fine: Int128 = 100_000_000

/// What is left of one purchase. Of shares that were sold before they were bought both are negative.
private struct Lot {
    var count: Int128, cost: Int128
}

private func share(_ whole: Int128, _ part: Int128, of count: Int128) throws -> Int128 {
    guard count != 0 else { return 0 }
    let (top, isTooHigh) = whole.multipliedReportingOverflow(by: part)
    guard !isTooHigh else { throw MoneyError.overflow }
    let half = count.magnitude / 2, result = Int128((top.magnitude + half) / count.magnitude)
    return (top < 0) != (count < 0) ? -result : result
}

private struct Lots {
    private var lots: [Lot] = []
    let basis: PortfolioOptions.Basis

    init(_ basis: PortfolioOptions.Basis) { self.basis = basis }

    var count: Int128 { lots.reduce(0) { $0 + $1.count } }
    var cost: Int128 { lots.reduce(0) { $0 + $1.cost } }

    mutating func open(_ count: Int128, for cost: Int128) { if count != 0 { lots.append(Lot(count: count, cost: cost)) } }

    /// Takes so many away, and says what they had cost.
    mutating func take(_ wanted: Int128) throws -> Int128 {
        if basis == .average {
            let whole = count, cost = cost
            guard whole != 0 else { return 0 }
            let gone = try share(cost, wanted, of: whole)
            lots = whole == wanted ? [] : [Lot(count: whole - wanted, cost: cost - gone)]
            return gone
        }
        var left = wanted, gone: Int128 = 0
        while left != 0, !lots.isEmpty {
            let place = basis == .firstIn ? 0 : lots.count - 1, lot = lots[place]
            if left.magnitude >= lot.count.magnitude {
                gone += lot.cost
                left -= lot.count
                lots.remove(at: place)
            } else {
                let part = try share(lot.cost, left, of: lot.count)
                gone += part
                lots[place] = Lot(count: lot.count - left, cost: lot.cost - part)
                left = 0
            }
        }
        return gone
    }

    /// More or fewer of them for the same money.
    mutating func split(by more: Int128) throws {
        let before = count
        guard before != 0, before + more != 0 else { return }
        for index in lots.indices { lots[index].count = try share(lots[index].count, before + more, of: before) }
    }

    /// Money that came back, or was paid on top, for all of them alike.
    mutating func change(by money: Int128) throws {
        let before = cost
        guard before != 0 else { return }
        for index in lots.indices { lots[index].cost = try share(lots[index].cost, before + money, of: before) }
    }
}

extension BookStore {
    public func portfolio(on day: String, _ options: PortfolioOptions = .init()) throws -> Portfolio {
        guard let document else { throw BookStoreError.cannotOpen }
        var shown: [Account] = [], types: [Guid: String] = [:]
        func visit(_ accounts: [Account]) {
            for account in accounts {
                types[account.guid] = account.accountType
                if ["STOCK", "MUTUAL"].contains(account.accountType), options.accounts?.contains(account.guid) ?? true { shown.append(account) }
                visit(account.children)
            }
        }
        visit(try accounts())
        guard let units = document.foreignUnits() else { return Portfolio(rows: [], total: .init(), isComplete: true) }
        let exchange = units.exchange, base = units.base, coins = units.coins

        /// In the book's own currency, at the price of the day of the report, as GnuCash has it.
        var rates: [CommodityRef: Rate] = [:]
        func rate(_ currency: CommodityRef) -> Rate? {
            if let known = rates[currency] { return known }
            let found = exchange.rate(currency, in: base, on: day, options.prices)
            rates[currency] = found
            return found
        }
        func worth(_ amount: Money, _ rate: Rate) throws -> Int128 {
            guard let one = Rate(Int128(max(amount.num.magnitude, 1)), Int128(amount.denom))?.times(rate) else { throw MoneyError.overflow }
            guard amount.num != 0 else { return 0 }
            let result = try share(one.num, fine, of: one.denom)
            return amount.num < 0 ? -result : result
        }
        func money(_ amount: Int128) throws -> Money {
            guard let part = Rate(Int128(amount.magnitude), fine), let one = Rate(1, 1) else { return .zero }
            guard let top = Int64(exactly: part.num), let bottom = Int64(exactly: part.denom) else { throw MoneyError.overflow }
            return try one.of(Money(num: amount < 0 ? -top : top, denom: bottom), coins: coins)
        }

        let all = try transactions().filter { !$0.voided && $0.date.prefix(10) <= day }.reversed().enumerated()
            .sorted { ($0.element.date.prefix(10), $0.offset) < ($1.element.date.prefix(10), $1.offset) }.map(\.element)
        // What was paid last is a price, too. Of the latest one the day does not matter.
        let priced = options.prices == .latest ? try transactions().filter { !$0.voided } : all
        var rows: [Portfolio.Row] = [], total = Portfolio.Sums(), isComplete = true
        for account in shown {
            guard let unit = units.units[account.guid] else { continue }
            var lots = Lots(options.basis), count: Int128 = 0, isUsed = false
            var (moneyIn, moneyOut, realized, income, fees): (Int128, Int128, Int128, Int128, Int128) = (0, 0, 0, 0, 0)
            for transaction in all where transaction.splits.contains(where: { $0.accountGuid == account.guid }) {
                isUsed = true
                guard let rate = rate(units.currencies[transaction.guid] ?? base) else {
                    isComplete = false
                    for split in transaction.splits where split.accountGuid == account.guid { count += try share(Int128((split.quantity ?? split.value).num), fine, of: Int128((split.quantity ?? split.value).denom)) }
                    continue
                }
                var moves: [(value: Int128, count: Int128)] = [], loose: Int128 = 0, earned: Int128 = 0, fee: Int128 = 0
                var (mine, whole): (Int128, Int128) = (0, 0)
                for split in transaction.splits {
                    let value = try worth(split.value, rate), quantity = split.quantity ?? split.value
                    switch types[split.accountGuid] {
                    case "INCOME": earned -= value
                    case "EXPENSE": fee += value
                    case "STOCK", "MUTUAL":
                        if quantity.num != 0 { whole += Int128(value.magnitude) }
                        guard split.accountGuid == account.guid else { continue }
                        if quantity.num == 0 { loose += value } else {
                            mine += Int128(value.magnitude)
                            moves.append((value, try share(Int128(quantity.num), fine, of: Int128(quantity.denom))))
                        }
                    default: break
                    }
                }
                // A fee for several kinds of shares is paid by each for its part.
                if whole != 0 { fee = try share(fee, mine, of: whole) }
                // The profit of a sale is written into the shares, without any of them, and against an income account. That is no dividend.
                if loose.signum() * earned.signum() > 0 {
                    let profit = loose.magnitude < earned.magnitude ? loose : earned
                    loose -= profit
                    earned -= profit
                }
                fees += fee
                income += earned
                var left = options.fees == .leftOut ? 0 : fee
                for (value, moved) in moves {
                    if value == 0 { try lots.split(by: moved) } else {
                        let isBuy = moved > 0, cost = isBuy ? value + (options.fees == .inBasis ? left : 0) : value + left
                        // What was sold before it was bought is closed first, or the other way round.
                        let held = lots.count, closes = held.signum() * moved.signum() < 0 ? (held.magnitude < moved.magnitude ? -held : moved) : 0
                        let closed = try share(cost, closes, of: moved)
                        if closes != 0 { realized -= closed + (try lots.take(-closes)) }
                        if closes != moved { lots.open(moved - closes, for: cost - closed) }
                        if isBuy {
                            // Shares for a dividend are not paid with new money.
                            moneyIn += value + left - max(0, earned)
                            if options.fees == .inGain { realized -= left }
                        } else {
                            moneyOut -= cost
                        }
                        left = 0
                    }
                    count += moved
                }
                if options.fees == .inGain { realized -= left }
                if loose != 0 {
                    if loose < 0 { moneyOut -= loose } else { moneyIn += loose }
                    try lots.change(by: loose)
                }
            }
            guard isUsed, count != 0 || options.showsEmpty else { continue }

            var price: (value: Money, currency: CommodityRef)?
            if options.prefersList { price = exchange.quote(unit, preferring: base, on: day, options.prices) }
            if price == nil {
                let last = priced.last { $0.splits.contains { $0.accountGuid == account.guid && $0.value.num != 0 && ($0.quantity ?? $0.value).num != 0 } }
                if let last, let split = last.splits.first(where: { $0.accountGuid == account.guid && $0.value.num != 0 && ($0.quantity ?? $0.value).num != 0 }) {
                    let quantity = split.quantity ?? split.value
                    let one = Rate(Int128(split.value.num.magnitude), Int128(split.value.denom))?.times(Rate(Int128(quantity.denom), Int128(quantity.num.magnitude)) ?? Rate(1, 1)!)
                    if let one, let num = Int64(exactly: one.num), let denom = Int64(exactly: one.denom) { price = (try Money(num: num, denom: denom), units.currencies[last.guid] ?? base) }
                }
            }
            var value: Int128 = 0
            if count != 0 {
                if let price, let rate = rate(price.currency) { value = try share(worth(price.value, rate), count, of: fine) } else { isComplete = false }
            }
            var sums = Portfolio.Sums()
            (sums.basis, sums.value, sums.moneyIn, sums.moneyOut) = (try money(lots.cost), try money(value), try money(moneyIn), try money(moneyOut))
            (sums.realized, sums.income, sums.fees) = (try money(realized), try money(income), try money(fees))
            sums.unrealized = try Money.subtract(sums.value, sums.basis)
            sums.gain = try Money.add(sums.realized, sums.unrealized)
            sums.back = try Money.add(sums.gain, sums.income)
            try total.add(sums)
            guard let held = Int64(exactly: count / 100) else { throw MoneyError.overflow }
            rows.append(.init(
                account: account.guid, name: account.name, shares: try Money(num: held, denom: 1_000_000).normalized(), price: price?.value,
                currency: (price?.currency ?? base).id, sums: sums))
        }
        return Portfolio(rows: rows, total: total, isComplete: isComplete)
    }
}
