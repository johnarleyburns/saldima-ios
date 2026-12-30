// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Every rule here was found by asking GnuCash 5.16, and is held by Fixtures/answers/average.json.

/// All that happened to one kind of shares, each time with what all of them have cost by then. A share that is sold had cost
/// the average.
public struct AverageCost: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case opened, bought, sold, soldShort, soldMoreShort, coveredShort, dividend, dividendOwed, reinvested, returned
        /// A gain that nobody was paid, and that counts as cost from then on.
        case distribution
        /// Only writes down the gain of a sale before it.
        case gain
        case split, merged, other
    }

    public struct Step: Equatable, Sendable {
        public let day: String
        public let words: String
        public let transaction: Guid
        public let kind: Kind
        /// How many came, and how many there are now. Negative for what is owed.
        public let moved: Money, left: Money
        /// All money is in the book's currency.
        public let paid: Money, dividend: Money, sold: Money, fees: Money
        /// Of what was sold.
        public let soldCost: Money, gross: Money, net: Money
        /// The gain as it was written down with the sale.
        public let written: Money
        /// Of all that is left, and of one of them.
        public let cost: Money, each: Money
        /// Since the first one.
        public let grossSoFar: Money, netSoFar: Money, withDividends: Money
        /// It closed something.
        public let isSale: Bool
    }

    public let steps: [Step]
    /// Everything has an exchange rate.
    public let isComplete: Bool
}

extension BookStore {
    /// With `capitalizes` what buying costs is a part of what the shares have cost, and otherwise it is taken from the gain.
    public func averageCost(of account: Guid, from: String, to: String, capitalizes: Bool = true, feeWord: String = "Fee") throws -> AverageCost {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let units = document.foreignUnits(), units.units[account] != nil else { return AverageCost(steps: [], isComplete: true) }
        var types: [Guid: String] = [:]
        func visit(_ accounts: [Account]) {
            for account in accounts {
                types[account.guid] = account.accountType
                visit(account.children)
            }
        }
        visit(try accounts())
        let exchange = units.exchange, base = units.base, coins = units.coins, fine: Int128 = 100_000_000
        func money(_ amount: Int128, _ parts: Int64) throws -> Money {
            let size = amount.magnitude * UInt128(parts), whole = size / UInt128(fine), rest = size % UInt128(fine), half = UInt128(fine) / 2
            let count = rest > half || rest == half && !whole.isMultiple(of: 2) ? whole + 1 : whole
            guard let num = Int64(exactly: count) else { throw MoneyError.overflow }
            return try Money(num: amount < 0 ? -num : num, denom: parts).normalized()
        }
        func money(_ amount: Int128) throws -> Money { try money(amount, coins) }
        func shares(_ count: Int128) throws -> Money { try money(count, 1_000_000) }

        let fees = document.feeSides(of: account, word: feeWord)
        let all = try transactions().filter { !$0.voided && $0.date.prefix(10) <= to }.reversed().enumerated()
            .sorted { ($0.element.date.prefix(10), $0.offset) < ($1.element.date.prefix(10), $1.offset) }.map(\.element)
        var (count, cost, grossSoFar, netSoFar, dividends): (Int128, Int128, Int128, Int128, Int128) = (0, 0, 0, 0, 0)
        // Gains of sales that nobody has written down yet.
        var unwritten: Int128 = 0
        var steps: [AverageCost.Step] = [], isComplete = true
        for transaction in all where transaction.splits.contains(where: { $0.accountGuid == account }) {
            let day = String(transaction.date.prefix(10))
            guard let rate = exchange.rate(units.currencies[transaction.guid] ?? base, in: base, on: day, .nearest) else {
                isComplete = false
                continue
            }
            func worth(_ amount: Money) throws -> Int128 {
                guard amount.num != 0 else { return 0 }
                guard let one = Rate(Int128(amount.num.magnitude), Int128(amount.denom))?.times(rate) else { throw MoneyError.overflow }
                let result = try share(one.num, fine, of: one.denom)
                return amount.num < 0 ? -result : result
            }
            var moves: [(value: Int128, count: Int128)] = [], loose: Int128 = 0, earned: Int128 = 0, fee: Int128 = 0, own: Int128 = 0
            var (mine, whole): (Int128, Int128) = (0, 0)
            for split in transaction.splits {
                let value = try worth(split.value), quantity = split.quantity ?? split.value
                switch types[split.accountGuid] {
                case "INCOME": earned -= value
                case "EXPENSE": fee += value
                case "STOCK", "MUTUAL":
                    if quantity.num != 0 { whole += Int128(value.magnitude) }
                    guard split.accountGuid == account else { continue }
                    if quantity.num != 0 {
                        mine += Int128(value.magnitude)
                        moves.append((value, try share(Int128(quantity.num), fine, of: Int128(quantity.denom))))
                    } else if let guid = split.guid, fees.contains(guid) { own += value } else { loose += value }
                default: break
                }
            }
            // A fee for several kinds of shares is paid by each for its part.
            if whole != 0 { fee = try share(fee, mine, of: whole) }
            fee += own
            var profit: Int128 = 0
            if loose.signum() * earned.signum() > 0 {
                profit = loose.magnitude < earned.magnitude ? loose : earned
                loose -= profit
                earned -= profit
            }
            var kind = AverageCost.Kind.other, (paid, sold, soldCost, gross, net): (Int128, Int128, Int128, Int128, Int128) = (0, 0, 0, 0, 0)
            var moved: Int128 = 0, isSale = false, left = fee
            for (value, more) in moves {
                moved += more
                if value == 0 {
                    // As many for the same money.
                    if kind == .other { kind = more.signum() * count.signum() < 0 ? .merged : .split }
                    count += more
                    continue
                }
                // What is there is closed first, and only the rest opens something new.
                let closes = count.signum() * more.signum() < 0 ? (count.magnitude < more.magnitude ? -count : more) : 0
                let closed = try share(value, closes, of: more), before = count
                if closes != 0 {
                    let gone = -closes == count ? cost : try share(cost, -closes, of: count)
                    isSale = true
                    kind = count > 0 ? .sold : .coveredShort
                    (sold, soldCost, gross) = (sold - closed, soldCost + gone, gross - closed - gone)
                    (count, cost) = (count + closes, cost - gone)
                    net -= left
                    left = 0
                }
                if closes != more {
                    let opens = value - closed
                    paid += opens
                    cost += opens
                    if capitalizes { cost += left } else { net -= left }
                    left = 0
                    if closes == 0 { kind = more > 0 ? (earned > 0 ? .reinvested : before == 0 ? .opened : .bought) : before == 0 ? .soldShort : .soldMoreShort }
                    count += more - closes
                }
            }
            net += gross
            if moves.isEmpty {
                if profit != 0 {
                    if unwritten.signum() * profit.signum() > 0 {
                        kind = .gain
                    } else {
                        // Not of any sale.
                        kind = .distribution
                        cost += profit
                        paid += profit
                    }
                } else if loose != 0 {
                    kind = .returned
                } else if earned != 0 {
                    kind = earned > 0 ? .dividend : .dividendOwed
                }
            }
            if loose != 0 {
                cost += loose
                paid += loose
            }
            // A fee that belongs to no purchase, but may belong to the shares.
            if left != 0 { if left == own, capitalizes { cost += left } else { net -= left } }
            if kind == .gain { unwritten -= profit } else if profit == 0 { unwritten += gross }
            (grossSoFar, netSoFar, dividends) = (grossSoFar + gross, netSoFar + net, dividends + earned)
            guard day >= from else { continue }
            steps.append(.init(
                day: day, words: transaction.description, transaction: transaction.guid, kind: kind, moved: try shares(moved), left: try shares(count),
                paid: try money(paid), dividend: try money(earned), sold: try money(sold), fees: try money(fee), soldCost: try money(soldCost), gross: try money(gross), net: try money(net),
                written: try money(isSale || kind == .gain ? profit : 0), cost: try money(cost), each: try money(count == 0 ? 0 : share(cost, fine, of: count)),
                grossSoFar: try money(grossSoFar), netSoFar: try money(netSoFar), withDividends: try money(netSoFar + dividends), isSale: isSale))
        }
        return AverageCost(steps: steps, isComplete: isComplete)
    }
}
