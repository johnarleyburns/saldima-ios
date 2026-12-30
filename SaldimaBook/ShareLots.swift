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

        mutating func add(_ other: Sums) throws {
            for path in [\Sums.bought, \.soldCost, \.sold, \.short, \.long, \.cost, \.value, \.openShort, \.openLong] {
                self[keyPath: path] = try Money.add(self[keyPath: path], other[keyPath: path])
            }
        }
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
    }

    public struct Row: Equatable, Sendable {
        public let account: Guid
        public let name: String
        public let lots: [Lot]
        public let sums: Sums
        /// Entries in no lot.
        public let loose: Int
    }

    public let rows: [Row]
    public let total: Sums
    public let isComplete: Bool
    /// Entries in no lot, also in accounts that have none.
    public let loose: Int
}

extension BookStore {
    public func shareLots(from: String, to: String, accounts chosen: Set<Guid>? = nil, showsClosed: Bool = true, _ prices: PriceSource = .before) throws -> ShareLots {
        guard let document else { throw BookStoreError.cannotOpen }
        var shown: [Account] = []
        func visit(_ accounts: [Account]) {
            for account in accounts {
                if ["STOCK", "MUTUAL"].contains(account.accountType), chosen?.contains(account.guid) ?? true { shown.append(account) }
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
            var entries: [Guid: [(day: String, count: Int128, value: Int128)]] = [:], loose = 0
            for transaction in all {
                for split in transaction.splits where split.accountGuid == account.guid {
                    let quantity = split.quantity ?? split.value
                    guard let lot = split.guid.flatMap({ sides[$0] }) else {
                        if quantity.num != 0 { loose += 1 }
                        continue
                    }
                    // Without shares it only writes down the gain.
                    guard quantity.num != 0 else { continue }
                    guard let rate = exchange.rate(units.currencies[transaction.guid] ?? base, in: base, on: to, prices), let worth = Rate(Int128(max(split.value.num.magnitude, 1)), Int128(split.value.denom))?.times(rate) else {
                        isComplete = false
                        continue
                    }
                    let value = split.value.num == 0 ? 0 : try part(worth.num, fine, of: worth.denom)
                    entries[lot, default: []].append((String(transaction.date.prefix(10)), try part(Int128(quantity.num), fine, of: Int128(quantity.denom)), value))
                }
            }
            unsorted += loose
            guard !titles.isEmpty else { continue }
            let quote = exchange.quote(unit, preferring: base, on: to, prices)
            let price = quote.flatMap { quote in exchange.rate(quote.currency, in: base, on: to, prices).flatMap { Rate(quote.value)?.times($0) } }
            var lots: [ShareLots.Lot] = [], whole = ShareLots.Sums()
            for (id, title) in titles {
                guard let moves = entries[id], let first = moves.first else { continue }
                var (count, cost): (Int128, Int128) = (0, 0), sums = ShareLots.Sums(), bought = first.day, purchases = 0, closed: String?, hasMoved = false
                var (into, soldCost, sold, short, long): (Int128, Int128, Int128, Int128, Int128) = (0, 0, 0, 0, 0)
                var rates = 0.0, weight = 0.0
                for move in moves {
                    let isIn = move.day >= from
                    hasMoved = hasMoved || isIn
                    if move.value == 0, count.signum() != 0 {
                        // More or fewer shares for the same money: a split.
                        count += move.count
                        closed = count == 0 ? move.day : nil
                    } else if count < 0 || count == 0 && move.count < 0 {
                        // Sold before they were bought: what came in first is what buying them back is measured by.
                        guard move.count > 0 else {
                            (count, cost, bought, purchases, closed) = (count + move.count, cost - move.value, move.day, purchases + 1, nil)
                            continue
                        }
                        let gone = move.count >= -count ? -cost : try part(-cost, move.count, of: -count)
                        (count, cost) = (count + move.count, cost + gone)
                        closed = count == 0 ? move.day : nil
                        guard isIn else { continue }
                        (soldCost, sold) = (soldCost + move.value, sold + gone)
                        if Self.isLong(bought, move.day) { long += gone - move.value } else { short += gone - move.value }
                    } else if move.count > 0 {
                        (count, cost, bought, purchases, closed) = (count + move.count, cost + move.value, move.day, purchases + 1, nil)
                        if isIn { into += move.value }
                    } else {
                        let gone = -move.count >= count ? cost : try part(cost, -move.count, of: count)
                        (count, cost) = (count + move.count, cost - gone)
                        closed = count == 0 ? move.day : nil
                        guard isIn else { continue }
                        (soldCost, sold) = (soldCost + gone, sold + move.value)
                        if Self.isLong(bought, move.day) { long += move.value - gone } else { short += move.value - gone }
                        if gone > 0, move.value > 0, let rate = Self.yearly(Double(move.value) / Double(gone), bought, move.day) { (rates, weight) = (rates + rate * Double(gone), weight + Double(gone)) }
                    }
                }
                guard closed == nil || showsClosed && hasMoved else { continue }
                (sums.bought, sums.soldCost, sums.sold, sums.short, sums.long, sums.cost) = (try money(into), try money(soldCost), try money(sold), try money(short), try money(long), try money(cost))
                var openRate: Int?
                if count != 0 {
                    if let price {
                        // First by the price, so that nothing is too large.
                        let value = try part(part(price.num, fine, of: price.denom), count, of: fine)
                        sums.value = try money(value)
                        let gain = try Money.subtract(sums.value, sums.cost)
                        if Self.isLong(bought, to) { sums.openLong = gain } else { sums.openShort = gain }
                        if cost > 0, value > 0 { openRate = Self.yearly(Double(value) / Double(cost), bought, to).map { Int(($0 * 10_000).rounded()) } }
                    } else {
                        isComplete = false
                    }
                }
                guard let left = Int64(exactly: count / 100) else { throw MoneyError.overflow }
                lots.append(.init(
                    title: title, opened: first.day, closed: closed, shares: try Money(num: left, denom: 1_000_000).normalized(), sums: sums,
                    rate: weight > 0 ? Int((rates / weight * 10_000).rounded()) : nil, openRate: openRate, isMixed: purchases > 1))
                try whole.add(sums)
            }
            guard !lots.isEmpty else { continue }
            try total.add(whole)
            rows.append(.init(account: account.guid, name: account.name, lots: lots, sums: whole, loose: loose))
        }
        return ShareLots(rows: rows, total: total, isComplete: isComplete, loose: unsorted)
    }

    /// Kept for more than a year.
    private static func isLong(_ first: String, _ last: String) -> Bool {
        guard let year = Int(first.prefix(4)) else { return false }
        return last > "\(year + 1)" + first.dropFirst(4)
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
