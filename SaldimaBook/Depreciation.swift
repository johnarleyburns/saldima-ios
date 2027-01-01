// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What is written off in a year. The percentages are those of the tables in Appendix A of Publication 946 of the American tax office.
public struct Depreciation: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        /// In all the years before.
        public let before: Money
        /// In this one.
        public let now: Money
    }

    public let parts: [Guid: Part]
    /// More than 40 percent of what was bought in the year came in its last three months, so other tables count for it.
    public let isMidQuarter: Bool

    public init(of assets: [DepreciatedAsset], in year: Int) throws {
        var crowded: [Int: Bool] = [:], parts: [Guid: Part] = [:]
        for asset in assets {
            let start = Self.date(asset.since).year
            if crowded[start] == nil { crowded[start] = try Self.isMidQuarter(assets, in: start) }
            var before = Money.zero, now = Money.zero
            if start <= year {
                for one in start...year {
                    before = try Money.add(before, now)
                    now = try Self.amount(asset, in: one, after: before, isMidQuarter: crowded[start] == true)
                }
            }
            // A vehicle is counted whole, as the limits are, and then the part for the business.
            parts[asset.id] = try .init(before: Self.part(before, 1_000 * asset.share), now: Self.part(now, 1_000 * asset.share))
        }
        (self.parts, isMidQuarter) = (parts, try crowded[year] ?? Self.isMidQuarter(assets, in: year))
    }

    // MARK: One of them

    private static func date(_ day: String) -> (year: Int, month: Int) {
        let numbers = day.split(separator: "-").compactMap { Int($0) }
        return numbers.count == 3 ? (numbers[0], numbers[1]) : (0, 1)
    }

    /// What section 179 took is no longer in it, and what the special allowance takes still is.
    private static func basis(_ asset: DepreciatedAsset) throws -> Money {
        guard asset.kind.isAmerican, !asset.kind.isBuilding else { return asset.cost }
        if asset.kind == .vehicle {
            let own = try part(asset.cost, 1_000 * asset.share)
            return asset.share > 50 ? try less(own, smaller(asset.atOnce, own)) : own
        }
        return try less(asset.cost, smaller(asset.atOnce, asset.cost))
    }

    private static func isMidQuarter(_ assets: [DepreciatedAsset], in year: Int) throws -> Bool {
        var all = Money.zero, late = Money.zero
        for asset in assets where asset.kind.isAmerican && !asset.kind.isBuilding {
            let start = date(asset.since)
            // One that was sold in the same year does not count.
            guard start.year == year, asset.until.map({ date($0).year }) != year else { continue }
            let basis = try basis(asset)
            all = try Money.add(all, basis)
            if start.month > 9 { late = try Money.add(late, basis) }
        }
        return try less(part(all, 40_000), late).num < 0
    }

    private static func amount(_ asset: DepreciatedAsset, in year: Int, after before: Money, isMidQuarter: Bool) throws -> Money {
        let start = date(asset.since), end = asset.until.map(date), left = try less(asset.cost, before)
        if let end, end.year < year { return .zero }
        guard asset.kind.isAmerican else { return try straight(asset, in: year, start, end) }
        let number = year - start.year
        if asset.kind.isBuilding {
            let table = buildingRates(asset.kind, month: start.month)
            guard number < table.count else { return .zero }
            guard let end, end.year == year else { return number == table.count - 1 ? left : try smaller(part(asset.cost, table[number]), left) }
            // Half of the month in which it came, and half of the month in which it went.
            let halves = number == 0 ? 2 * (end.month - start.month) : 2 * end.month - 1
            let whole = asset.kind == .home ? 3_636 : 2_564
            return try smaller(Money.multiply(part(asset.cost, whole), Money(num: Int64(halves), denom: 24)).roundedHalfUp(toFraction: 100).normalized(), left)
        }
        // What came and went in the same year is not written off at all.
        if let end, end.year == start.year { return .zero }
        let quarter = (start.month + 2) / 3
        if asset.kind == .vehicle { return try vehicle(asset, number, left: left, quarter: isMidQuarter ? quarter : 0, lastMonth: end.flatMap { $0.year == year ? $0.month : nil }, from: start.year) }
        let table = rates(asset.kind, quarter: isMidQuarter ? quarter : 0)
        guard number < table.count else { return .zero }
        let base = try basis(asset), special = try part(base, 1_000 * min(max(asset.allowance, 0), 100)), rest = try less(base, special)
        if let end, end.year == year {
            return try smaller(part(part(rest, table[number] * 10), lastShare(end.month, isMidQuarter)), left)
        }
        if number == table.count - 1 { return left }
        let usual = try part(rest, table[number] * 10)
        return number > 0 ? try smaller(usual, left) : try Money.add(Money.add(less(asset.cost, base), special), usual)
    }

    /// What counts of the last year, in thousandths of a percent.
    private static func lastShare(_ month: Int, _ isMidQuarter: Bool) -> Int { isMidQuarter ? 25_000 * ((month + 2) / 3) - 12_500 : 50_000 }

    /// The `number`th year after the one in which it came, as if all of its use were for the business.
    private static func vehicle(_ asset: DepreciatedAsset, _ number: Int, left: Money, quarter: Int, lastMonth: Int?, from start: Int) throws -> Money {
        guard asset.share > 0 else { return .zero }
        // For half of its use or less there is only the straight line.
        let isMostly = asset.share > 50, allowance = isMostly ? min(max(asset.allowance, 0), 100) : 0
        let limits = asset.isHeavy == true ? nil : DepreciationLimits.car(from: start)
        func most(_ number: Int) throws -> Money? { try limits.map { try Money(num: $0[min(number, 3)] + (number == 0 && allowance > 0 ? 8_000 : 0), denom: 1) } }
        // What section 179 takes was typed for the business alone.
        let whole = try Money.multiply(asset.atOnce, Money(num: 100, denom: Int64(asset.share)).normalized()).roundedHalfUp(toFraction: 100)
        let quick = isMostly ? try smaller(whole, asset.cost) : .zero
        let base = try less(asset.cost, quick), special = try part(base, 1_000 * allowance)
        var rest = try less(base, special)
        // Revenue Procedure 2019-13: what was over the first limit goes by the table. It is for cars that came before 2023.
        if number > 0, allowance == 100, quick.num == 0, (2018...2022).contains(start), let first = try most(0), try less(asset.cost, first).num > 0 { rest = try less(asset.cost, first) }
        let table = isMostly ? rates(.five, quarter: quarter) : evenRates(quarter: quarter)
        var amount = Money.zero
        if number < table.count {
            amount = try part(rest, table[number] * 10)
            if number == 0 { amount = try Money.add(amount, Money.add(quick, special)) }
            if let lastMonth {
                amount = try part(amount, lastShare(lastMonth, quarter > 0))
            } else if number == table.count - 1, try smaller(less(left, amount), Money(num: 1, denom: 1)) == less(left, amount) {
                // Only cents are missing.
                amount = left
            }
        } else if limits != nil, lastMonth == nil {
            // What the limits held back follows after the last year of the table.
            amount = left
        }
        if let most = try most(number) { amount = try smaller(amount, most) }
        return try smaller(amount, left)
    }

    /// From the month in which it came up to the one before it went.
    private static func straight(_ asset: DepreciatedAsset, in year: Int, _ start: (year: Int, month: Int), _ end: (year: Int, month: Int)?) throws -> Money {
        let months = 12 * max(asset.years, 1)
        func upTo(_ year: Int, _ month: Int) -> Int { min(max((year - start.year) * 12 + month - start.month + 1, 0), months) }
        func sum(_ count: Int) throws -> Money { try Money.multiply(asset.cost, Money(num: Int64(count), denom: Int64(months))).roundedHalfUp(toFraction: 100) }
        let last = end.flatMap { $0.year == year ? $0.month - 1 : nil } ?? 12
        return try less(sum(max(upTo(year, last), upTo(year - 1, 12))), sum(upTo(year - 1, 12)))
    }

    // MARK: Amounts

    private static func less(_ left: Money, _ right: Money) throws -> Money { try Money.subtract(left, right).normalized() }
    private static func smaller(_ left: Money, _ right: Money) throws -> Money { try less(left, right).num < 0 ? left : right }
    /// So many thousandths of a percent, to the cent.
    private static func part(_ amount: Money, _ rate: Int) throws -> Money {
        try Money.multiply(amount, Money(num: Int64(rate), denom: 100_000).normalized()).roundedHalfUp(toFraction: 100).normalized()
    }

    // MARK: Tables

    /// The straight line over five years, in the same way.
    static func evenRates(quarter: Int) -> [Int] {
        let first = [1_000, 1_750, 1_250, 750, 250][quarter]
        return [first, 2_000, 2_000, 2_000, 2_000, 2_000 - first]
    }

    /// In hundredths of a percent, for the half-year convention (0) or the quarter in which it came (1 to 4).
    static func rates(_ kind: DepreciationKind, quarter: Int) -> [Int] {
        switch kind {
        case .five, .vehicle:
            [
                [2000, 3200, 1920, 1152, 1152, 576], [3500, 2600, 1560, 1101, 1101, 138], [2500, 3000, 1800, 1137, 1137, 426], [1500, 3400, 2040, 1224, 1130, 706],
                [500, 3800, 2280, 1368, 1094, 958],
            ][quarter]
        case .seven:
            [
                [1429, 2449, 1749, 1249, 893, 892, 893, 446], [2500, 2143, 1531, 1093, 875, 874, 875, 109], [1785, 2347, 1676, 1197, 887, 887, 887, 334],
                [1071, 2551, 1822, 1302, 930, 885, 886, 553], [357, 2755, 1968, 1406, 1004, 873, 873, 764],
            ][quarter]
        case .fifteen:
            [
                [500, 950, 855, 770, 693, 623, 590, 590, 591, 590, 591, 590, 591, 590, 591, 295],
                [875, 913, 821, 739, 665, 599, 590, 591, 590, 591, 590, 591, 590, 591, 590, 74],
                [625, 938, 844, 759, 683, 615, 591, 590, 591, 590, 591, 590, 591, 590, 591, 221],
                [375, 963, 866, 780, 702, 631, 590, 590, 591, 590, 591, 590, 591, 590, 591, 369],
                [125, 988, 889, 800, 720, 648, 590, 590, 590, 591, 590, 591, 590, 591, 590, 517],
            ][quarter]
        case .home, .building, .straight: []
        }
    }

    /// In thousandths of a percent, by the month in which it came.
    static func buildingRates(_ kind: DepreciationKind, month: Int) -> [Int] {
        guard kind == .home else { return [107 + 214 * (12 - month)] + [Int](repeating: 2_564, count: 38) + [107 + 214 * (month - 1)] }
        // Half a month is 1/660 of 27.5 years.
        func share(_ halves: Int) -> Int { (200_000 * halves + 660) / 1_320 }
        let isEarly = month < 7
        let middle = (10...27).map { $0.isMultiple(of: 2) == isEarly ? 3_637 : 3_636 }
        let last = isEarly ? [share(11 + 2 * month)] : [3_636, share(2 * month - 13)]
        return [share(25 - 2 * month)] + [Int](repeating: 3_636, count: 8) + middle + last
    }
}
