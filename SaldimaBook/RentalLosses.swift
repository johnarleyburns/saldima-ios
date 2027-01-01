// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What Form 8582 asks about the houses of one year.
public struct RentalLimits: Equatable, Sendable {
    public var year: RentalYear
    /// Losses of the years before that were not allowed, by the number of the house.
    public var carried: [Int: Money]
    /// Houses that the limit does not reach.
    public var free: Set<Int>

    public init(year: RentalYear = .init(), carried: [Int: Money] = [:], free: Set<Int> = []) { (self.year, self.carried, self.free) = (year, carried, free) }
}

/// How much of the losses of houses counts. It is for somebody who takes part in renting them out and has no other passive income.
public struct RentalLosses: Equatable, Sendable {
    /// Line 22 of Schedule E, zero or less, for each house with a loss of this year or an earlier one.
    public let allowed: [Int: Money]
    /// What goes on to the next year, by the number of the house.
    public let later: [Int: Money]

    /// `results` is line 21. Nil when the income of the year decides and nobody entered it.
    public init?(of results: [Int: Money], _ limits: RentalLimits) throws {
        var allowed: [Int: Money] = [:], later: [Int: Money] = [:], open: [(house: Int, loss: Money)] = []
        var gains = Money.zero, losses = Money.zero
        for (house, result) in results.sorted(by: { $0.key < $1.key }) {
            let carried = limits.free.contains(house) ? Money.zero : limits.carried[house] ?? .zero, overall = try Money.subtract(result, carried).normalized()
            if result.num < 0 || carried.num > 0 { allowed[house] = try Money.subtract(result.num < 0 ? result : .zero, carried).normalized() }
            guard !limits.free.contains(house) else { continue }
            if overall.num < 0 {
                open.append((house, overall.negated()))
                losses = try Money.subtract(losses, overall)
            } else {
                gains = try Money.add(gains, overall)
            }
        }
        let over = try Money.subtract(losses, gains).normalized()
        if over.num > 0 {
            guard let allowance = try Self.allowance(limits.year) else { return nil }
            var rest = try Money.subtract(over, allowance).normalized()
            if rest.num > 0 {
                let all = rest
                for (place, one) in open.enumerated() {
                    // By what each house lost. The cents that are left over are the last one's.
                    let ratio = try Money(num: Self.cents(one.loss), denom: Self.cents(losses)).normalized()
                    let part = place == open.count - 1 ? rest : try Money.multiply(all, ratio).roundedHalfUp(toFraction: 100).normalized()
                    rest = try Money.subtract(rest, part).normalized()
                    later[one.house] = part
                    allowed[one.house] = try Money.add(allowed[one.house] ?? .zero, part).normalized()
                }
            }
        }
        (self.allowed, self.later) = (allowed, later)
    }

    /// Half of what the income is below 150,000, and no more than 25,000. For a separate return it is half of that, and nothing for two who live together.
    static func allowance(_ year: RentalYear) throws -> Money? {
        guard year.filing != .separate else { return .zero }
        guard let income = year.income else { return nil }
        let (end, most): (Int64, Int64) = year.filing == .apart ? (75_000, 12_500) : (150_000, 25_000)
        let half = try Money.multiply(Money.subtract(Money(num: end, denom: 1), income), Money(num: 1, denom: 2)).roundedHalfUp(toFraction: 100).normalized(), limit = try Money(num: most, denom: 1)
        return half.num <= 0 ? .zero : try Money.subtract(half, limit).num > 0 ? limit : half
    }

    private static func cents(_ amount: Money) throws -> Int64 {
        let rounded = try amount.roundedHalfUp(toFraction: 100)
        return rounded.num * (100 / rounded.denom)
    }
}
