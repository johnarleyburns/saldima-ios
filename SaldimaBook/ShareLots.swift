// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Every rule here was found by asking GnuCash 5.16, and is held by Fixtures/answers/lots.json.

/// What became of shares that were bought together, as somebody has put them into lots in GnuCash.
public struct ShareLots: Equatable, Sendable {
    public struct Sums: Equatable, Sendable {
        /// Bought in this time, and sold in it: what those had cost, and what came in for them.
        public internal(set) var bought = Money.zero, soldCost = Money.zero, sold = Money.zero
        /// Gains of what was sold within a year, and of what was kept for longer.
        public internal(set) var short = Money.zero, long = Money.zero
        /// What is left on the last day.
        public internal(set) var cost = Money.zero, value = Money.zero, openShort = Money.zero, openLong = Money.zero
        /// The part of what was sold that was kept for longer.
        public internal(set) var soldCostLong = Money.zero, soldLong = Money.zero

        /// The gain of what was sold, and of what is left, in hundredths of a percent of what it had cost.
        public var returned: Int? { Self.share([short, long], of: soldCost) }
        public var openReturned: Int? { Self.share([openShort, openLong], of: cost) }

        private static func share(_ gains: [Money], of cost: Money) -> Int? {
            guard cost.num != 0, let gain = try? gains.reduce(.zero, Money.add) else { return nil }
            return Int((Double(gain.num) / Double(gain.denom) / (Double(cost.num) / Double(cost.denom)) * 10_000).rounded())
        }

        mutating func add(_ other: Sums) throws {
            for path in [\Sums.bought, \.soldCost, \.sold, \.short, \.long, \.cost, \.value, \.openShort, \.openLong, \.soldCostLong, \.soldLong] {
                self[keyPath: path] = try Money.add(self[keyPath: path], other[keyPath: path])
            }
        }
    }

    /// One purchase or sale.
    public struct Entry: Equatable, Sendable {
        public let day: String
        /// Negative when they were sold, and what is left after it.
        public let shares: Money, left: Money
        public let value: Money
        /// What those had cost that were sold. Nil of a purchase, and before this time.
        public let cost: Money?
        public let isLong: Bool
    }

    public struct Lot: Equatable, Sendable {
        public let title: String
        public let opened: String
        /// Nil while something is left.
        public let closed: String?
        /// What is left.
        public let shares: Money
        public let sums: Sums
        /// Gains in a year, in hundredths of a percent, of what was sold and of what is left. Nil when there is nothing to say.
        public let rate: Int?, openRate: Int?
        /// It was bought more than once, so how long it was kept is not certain. The last purchase counts.
        public let isMixed: Bool
        /// Those in this time.
        public let entries: [Entry]
        /// More were sold than there were.
        public let dropsBelowZero: Bool
        /// The gain that is written in the book, where it is not the one of the sales.
        public let written: Money?
    }

    public struct Row: Equatable, Sendable {
        public let account: Guid
        public let name: String
        public let lots: [Lot]
        public let sums: Sums
        /// Entries in no lot.
        public let loose: Int
        public let looseEntries: [Entry]
        /// All that the account has, where its lots have more or less.
        public let held: Money?
        /// Gains in a year of all lots together, each counted by its shares.
        public let rate: Int?, openRate: Int?

        func has(_ warning: Warning) -> Bool {
            switch warning {
            case .mixed: lots.contains(where: \.isMixed)
            case .belowZero: lots.contains(where: \.dropsBelowZero)
            case .untitled: lots.contains(where: \.title.isEmpty)
            case .gains: lots.contains { $0.written != nil }
            case .unsorted: loose > 0
            case .balance: held != nil
            }
        }
    }

    /// What may be wrong with an account or one of its lots.
    public enum Warning: String, CaseIterable, Sendable { case mixed, belowZero, untitled, gains, unsorted, balance }

    public struct Options: Equatable, Sendable {
        /// Nil for all of them.
        public var accounts: Set<Guid>?
        public var showsClosed = true
        /// Accounts without any lot, and those that have no shares on the last day.
        public var showsUnsorted = false
        public var showsEmpty = true
        /// Only accounts that have one of these. Nil for all accounts.
        public var warnings: Set<Warning>?
        /// What was kept for more than this counts as long, in years.
        public var years = 1.0
        public var prices = PriceSource.before

        public init() {}
    }

    public let rows: [Row]
    public let total: Sums
    public let isComplete: Bool
    /// Entries in no lot, also in accounts that have none.
    public let loose: Int
}

extension BookStore {
    public func shareLots(from: String, to: String, _ options: ShareLots.Options = .init()) throws -> ShareLots {
        guard let document else { throw BookStoreError.cannotOpen }
        let (prices, showsClosed) = (options.prices, options.showsClosed)
        var shown: [Account] = []
        func visit(_ accounts: [Account]) {
            for account in accounts {
                if ["STOCK", "MUTUAL"].contains(account.accountType), options.accounts?.contains(account.guid) ?? true { shown.append(account) }
                visit(account.children)
            }
        }
        visit(try accounts())
        guard let units = document.foreignUnits() else { return ShareLots(rows: [], total: .init(), isComplete: true, loose: 0) }
        let exchange = units.exchange, base = units.base, coins = units.coins, fine: Int128 = 100_000_000
        func money(_ amount: Int128) throws -> Money {
            let size = amount.magnitude * UInt128(coins), whole = size / UInt128(fine), rest = size % UInt128(fine), half = UInt128(fine) / 2
            let count = rest > half || rest == half && !whole.isMultiple(of: 2) ? whole + 1 : whole
            guard let num = Int64(exactly: count) else { throw MoneyError.overflow }
            return try Money(num: amount < 0 ? -num : num, denom: coins).normalized()
        }
        func shares(_ count: Int128) throws -> Money {
            guard let count = Int64(exactly: count / 100) else { throw MoneyError.overflow }
            return try Money(num: count, denom: 1_000_000).normalized()
        }
        func part(_ whole: Int128, _ part: Int128, of count: Int128) throws -> Int128 {
            guard count != 0 else { return 0 }
            let (top, isTooHigh) = whole.multipliedReportingOverflow(by: part)
            guard !isTooHigh else { throw MoneyError.overflow }
            return top / count
        }
        let all = try transactions().filter { !$0.voided && $0.date.prefix(10) <= to }.reversed().enumerated()
            .sorted { ($0.element.date.prefix(10), $0.offset) < ($1.element.date.prefix(10), $1.offset) }.map(\.element)
        var rows: [ShareLots.Row] = [], total = ShareLots.Sums(), isComplete = true, unsorted = 0
        for account in shown {
            guard let unit = units.units[account.guid] else { continue }
            let (titles, sides) = document.shareLots(of: account.guid)
            var entries: [Guid: [(day: String, count: Int128, value: Int128)]] = [:], loose: [ShareLots.Entry] = [], held: Int128 = 0, written: [Guid: Int128] = [:]
            for transaction in all {
                for split in transaction.splits where split.accountGuid == account.guid {
                    let quantity = split.quantity ?? split.value
                    let count = try part(Int128(quantity.num), fine, of: Int128(quantity.denom)), day = String(transaction.date.prefix(10))
                    held += count
                    guard let lot = split.guid.flatMap({ sides[$0] }) else {
                        if quantity.num != 0 {
                            let worth = try exchange.rate(units.currencies[transaction.guid] ?? base, in: base, on: to, prices)?.of(split.value, coins: coins) ?? split.value
                            loose.append(.init(day: day, shares: try shares(count), left: try shares(held), value: worth.num < 0 ? worth.negated() : worth, cost: nil, isLong: false))
                        }
                        continue
                    }
                    guard let rate = exchange.rate(units.currencies[transaction.guid] ?? base, in: base, on: to, prices), let worth = Rate(Int128(max(split.value.num.magnitude, 1)), Int128(split.value.denom))?.times(rate) else {
                        isComplete = false
                        continue
                    }
                    let value = split.value.num == 0 ? 0 : try part(worth.num, fine, of: worth.denom)
                    let signed = split.value.num < 0 ? -abs(value) : value
                    // Without shares it only writes down the gain.
                    if quantity.num == 0 {
                        if day >= from { written[lot, default: 0] += signed }
                    } else {
                        entries[lot, default: []].append((day, count, value))
                    }
                }
            }
            unsorted += loose.count
            guard !titles.isEmpty || options.showsUnsorted, options.showsEmpty || held != 0 else { continue }
            let quote = exchange.quote(unit, preferring: base, on: to, prices)
            let price = quote.flatMap { quote in exchange.rate(quote.currency, in: base, on: to, prices).flatMap { Rate(quote.value)?.times($0) } }
            var lots: [ShareLots.Lot] = [], whole = ShareLots.Sums(), inLots: Int128 = 0
            var all = (rates: 0.0, weight: 0.0, openRates: 0.0, openWeight: 0.0)
            for (id, title) in titles {
                guard let moves = entries[id], let first = moves.first else { continue }
                var (count, cost): (Int128, Int128) = (0, 0), sums = ShareLots.Sums(), bought = first.day, purchases = 0, closed: String?, hasMoved = false
                var (into, soldCost, sold, short, long): (Int128, Int128, Int128, Int128, Int128) = (0, 0, 0, 0, 0)
                var rates = 0.0, weight = 0.0, entries: [ShareLots.Entry] = [], isBelow = false, (longCost, longSold): (Int128, Int128) = (0, 0)
                func note(_ move: (day: String, count: Int128, value: Int128), cost: Int128? = nil, isLong: Bool = false) throws {
                    guard move.day >= from else { return }
                    entries.append(.init(day: move.day, shares: try shares(move.count), left: try shares(count), value: try money(abs(move.value)), cost: try cost.map(money), isLong: isLong))
                }
                for move in moves {
                    let isIn = move.day >= from
                    hasMoved = hasMoved || isIn
                    if move.value == 0, count.signum() != 0 {
                        // More or fewer shares for the same money: a split.
                        count += move.count
                        closed = count == 0 ? move.day : nil
                        try note(move)
                    } else if count < 0 || count == 0 && move.count < 0 {
                        // Sold before they were bought: what came in first is what buying them back is measured by.
                        guard move.count > 0 else {
                            (count, cost, bought, purchases, closed) = (count + move.count, cost - move.value, move.day, purchases + 1, nil)
                            isBelow = true
                            try note(move)
                            continue
                        }
                        let gone = move.count >= -count ? -cost : try part(-cost, move.count, of: -count)
                        (count, cost) = (count + move.count, cost + gone)
                        closed = count == 0 ? move.day : nil
                        let isLong = Self.isLong(bought, move.day, options.years)
                        try note(move, cost: gone, isLong: isLong)
                        guard isIn else { continue }
                        (soldCost, sold) = (soldCost + move.value, sold + gone)
                        if isLong { (long, longCost, longSold) = (long + gone - move.value, longCost + move.value, longSold + gone) } else { short += gone - move.value }
                    } else if move.count > 0 {
                        (count, cost, bought, purchases, closed) = (count + move.count, cost + move.value, move.day, purchases + 1, nil)
                        if isIn { into += move.value }
                        try note(move)
                    } else {
                        let gone = -move.count >= count ? cost : try part(cost, -move.count, of: count)
                        (count, cost) = (count + move.count, cost - gone)
                        closed = count == 0 ? move.day : nil
                        isBelow = isBelow || count < 0
                        let isLong = Self.isLong(bought, move.day, options.years)
                        try note(move, cost: gone, isLong: isLong)
                        guard isIn else { continue }
                        (soldCost, sold) = (soldCost + gone, sold + move.value)
                        if isLong { (long, longCost, longSold) = (long + move.value - gone, longCost + gone, longSold + move.value) } else { short += move.value - gone }
                        if gone > 0, move.value > 0, let rate = Self.yearly(Double(move.value) / Double(gone), bought, move.day) { (rates, weight) = (rates + rate * Double(-move.count), weight + Double(-move.count)) }
                    }
                }
                inLots += count
                guard closed == nil || showsClosed && hasMoved else { continue }
                (sums.soldCostLong, sums.soldLong) = (try money(longCost), try money(longSold))
                (sums.bought, sums.soldCost, sums.sold, sums.short, sums.long, sums.cost) = (try money(into), try money(soldCost), try money(sold), try money(short), try money(long), try money(cost))
                var openRate: Int?
                if count != 0 {
                    if let price {
                        // First by the price, so that nothing is too large.
                        let value = try part(part(price.num, fine, of: price.denom), count, of: fine)
                        sums.value = try money(value)
                        let gain = try Money.subtract(sums.value, sums.cost)
                        if Self.isLong(bought, to, options.years) { sums.openLong = gain } else { sums.openShort = gain }
                        if cost > 0, value > 0, let rate = Self.yearly(Double(value) / Double(cost), bought, to) {
                            openRate = Int((rate * 10_000).rounded())
                            (all.openRates, all.openWeight) = (all.openRates + rate * Double(count), all.openWeight + Double(count))
                        }
                    } else {
                        isComplete = false
                    }
                }
                (all.rates, all.weight) = (all.rates + rates, all.weight + weight)
                let gain = try Money.add(sums.short, sums.long), told = try money(written[id] ?? 0)
                lots.append(.init(
                    title: title, opened: first.day, closed: closed, shares: try shares(count), sums: sums,
                    rate: weight > 0 ? Int((rates / weight * 10_000).rounded()) : nil, openRate: openRate, isMixed: purchases > 1, entries: entries,
                    dropsBelowZero: isBelow, written: told == gain.normalized() ? nil : told))
                try whole.add(sums)
            }
            guard !lots.isEmpty || options.showsUnsorted else { continue }
            func rate(_ sum: Double, _ weight: Double) -> Int? { weight > 0 ? Int((sum / weight * 10_000).rounded()) : nil }
            let row = ShareLots.Row(
                account: account.guid, name: account.name, lots: lots, sums: whole, loose: loose.count, looseEntries: loose, held: inLots == held ? nil : try shares(held),
                rate: rate(all.rates, all.weight), openRate: rate(all.openRates, all.openWeight))
            guard options.warnings?.contains(where: row.has) ?? true else { continue }
            try total.add(whole)
            rows.append(row)
        }
        return ShareLots(rows: rows, total: total, isComplete: isComplete, loose: unsorted)
    }

    /// Kept for more than so many years, by the calendar. A part of a year is that part of the days until the next anniversary.
    static func isLong(_ first: String, _ last: String, _ years: Double) -> Bool {
        guard let year = Int(first.prefix(4)) else { return false }
        let whole = Int(years), start = "\(year + whole)" + first.dropFirst(4), end = "\(year + whole + 1)" + first.dropFirst(4)
        guard years > Double(whole), let from = ReportBook.date(start), let to = ReportBook.date(end), let day = ReportBook.date(last) else { return last > start }
        return last > start && Double(ReportBook.days(from, day)) > (years - Double(whole)) * Double(ReportBook.days(from, to))
    }

    /// What the same gain would be in a year. Nil within the first day.
    private static func yearly(_ factor: Double, _ first: String, _ last: String) -> Double? {
        guard let start = ReportBook.date(first), let end = ReportBook.date(last) else { return nil }
        let days = ReportBook.days(start, end)
        guard days > 0 else { return nil }
        let rate = pow(factor, 365.25 / Double(days)) - 1
        return rate.isFinite && rate < 1_000_000 ? rate : nil
    }
}
