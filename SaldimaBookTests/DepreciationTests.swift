// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Checked against Appendix A of IRS Publication 946.
@Suite("What is written off over the years")
struct DepreciationTests {
    private let ids = SystemIDGenerator()

    private func asset(
        _ dollars: Int64, _ since: String, _ kind: DepreciationKind, years: Int = 10, atOnce: Int64 = 0, allowance: Int = 0, until: String? = nil
    ) throws -> DepreciatedAsset {
        DepreciatedAsset(
            id: ids.guid(), name: since, cost: try Money(num: dollars * 100, denom: 100), since: since, kind: kind, years: years, atOnce: try Money(num: atOnce * 100, denom: 100), allowance: allowance,
            until: until, expense: ids.guid(), writtenOff: ids.guid())
    }

    private func car(_ dollars: Int64, _ since: String, atOnce: Int64 = 0, allowance: Int = 0, until: String? = nil, use: Int = 100, isHeavy: Bool = false) throws -> DepreciatedAsset {
        var car = try asset(dollars, since, .vehicle, atOnce: atOnce, allowance: allowance, until: until)
        (car.use, car.isHeavy) = (use, isHeavy)
        return car
    }

    private func amounts(_ asset: DepreciatedAsset, _ years: ClosedRange<Int>, with others: [DepreciatedAsset] = []) throws -> [String] {
        try years.map { year in try #require(Depreciation(of: [asset] + others, in: year).parts[asset.id]).now.formatted(fraction: 100) }
    }

    @Test("each table takes all of it, and a few of their numbers are those that are printed")
    func tables() {
        for kind in [DepreciationKind.five, .seven, .fifteen] {
            for quarter in 0...4 { #expect(Depreciation.rates(kind, quarter: quarter).reduce(0, +) == 10_000, "\(kind) \(quarter)") }
        }
        for month in 1...12 {
            let home = Depreciation.buildingRates(.home, month: month), shop = Depreciation.buildingRates(.building, month: month)
            #expect(home.reduce(0, +) == 100_000 && home.count == (month < 7 ? 28 : 29) && shop.reduce(0, +) == 100_000 && shop.count == 40, "\(month)")
        }
        #expect((1...12).map { Depreciation.buildingRates(.home, month: $0)[0] } == [3485, 3182, 2879, 2576, 2273, 1970, 1667, 1364, 1061, 758, 455, 152])
        #expect((1...12).map { Depreciation.buildingRates(.building, month: $0)[0] } == [2461, 2247, 2033, 1819, 1605, 1391, 1177, 963, 749, 535, 321, 107])
    }

    @Test("a house goes by the month, until nothing is left or it is sold")
    func house() throws {
        #expect(try amounts(asset(160_000, "2025-06-15", .home), 2024...2026) == ["0.00", "3152.00", "5817.60"])
        let odd = try asset(161_237, "2025-09-30", .home), last = try #require(Depreciation(of: [odd], in: 2060).parts[odd.id])
        #expect(try last.before == odd.cost.normalized() && last.now.num == 0 && amounts(odd, 2053...2055).last == "0.00")
        // Half of September still counts.
        #expect(try amounts(asset(160_000, "2025-06-15", .home, until: "2026-09-20"), 2025...2027) == ["3152.00", "4120.80", "0.00"])
        #expect(try amounts(asset(390_000, "2026-01-31", .building), 2026...2027) == ["9597.90", "9999.60"])
    }

    @Test("furniture has section 179 first, then the special allowance, then the table")
    func furniture() throws {
        #expect(try amounts(asset(10_000, "2025-03-01", .five), 2025...2031) == ["2000.00", "3200.00", "1920.00", "1152.00", "1152.00", "576.00", "0.00"])
        #expect(try amounts(asset(10_000, "2025-03-01", .five, atOnce: 1_000, allowance: 40), 2025...2026) == ["5680.00", "1728.00"])
        #expect(try amounts(asset(10_000, "2025-03-01", .seven, allowance: 100), 2025...2026) == ["10000.00", "0.00"])
        #expect(try amounts(asset(10_000, "2025-03-01", .seven, atOnce: 20_000), 2025...2026) == ["10000.00", "0.00"])
        // Sold: half a year, and nothing when it came in the same one.
        #expect(try amounts(asset(10_000, "2025-03-01", .five, until: "2026-02-01"), 2025...2027) == ["2000.00", "1600.00", "0.00"])
        #expect(try amounts(asset(10_000, "2025-03-01", .five, until: "2025-12-01"), 2025...2026) == ["0.00", "0.00"])
    }

    @Test("when more than 40 percent came in the last three months, each quarter has its own table")
    func quarters() throws {
        let early = try asset(10_000, "2025-03-01", .five), late = try asset(10_000, "2025-11-01", .five), house = try asset(900_000, "2025-12-01", .home)
        #expect(try Depreciation(of: [early, late, house], in: 2025).isMidQuarter)
        #expect(try amounts(early, 2025...2026, with: [late]) == ["3500.00", "2600.00"] && amounts(late, 2025...2026, with: [early]) == ["500.00", "3800.00"])
        // Exactly 40 percent is not more, a house does not count, and what section 179 took does not either.
        #expect(try !Depreciation(of: [asset(6_000, "2025-03-01", .five), asset(4_000, "2025-11-01", .five), house], in: 2025).isMidQuarter)
        #expect(try !Depreciation(of: [early, asset(10_000, "2025-11-01", .five, atOnce: 5_000)], in: 2025).isMidQuarter)
        #expect(try amounts(asset(10_000, "2025-11-01", .five, until: "2026-05-01"), 2025...2026, with: [early]) == ["500.00", "1425.00"])
    }

    @Test("a car has a limit for each year, and what it held back follows at the end")
    func cars() throws {
        #expect(try amounts(car(50_000, "2026-03-01"), 2026...2032) == ["10000.00", "16000.00", "9600.00", "5760.00", "5760.00", "2880.00", "0.00"])
        #expect(try amounts(car(80_000, "2026-03-01"), 2026...2035) == ["12300.00", "19800.00", "11900.00", "7160.00", "7160.00", "4608.00", "7160.00", "7160.00", "2752.00", "0.00"])
        #expect(try amounts(car(80_000, "2026-03-01", allowance: 100), 2026...2033) == ["20300.00", "0.00", "0.00", "0.00", "0.00", "0.00", "7160.00", "7160.00"])
        // The example of Revenue Procedure 2019-13.
        #expect(try amounts(car(60_000, "2018-03-01", allowance: 100), 2018...2025) == ["18000.00", "13440.00", "8064.00", "4838.40", "4838.40", "2419.20", "5760.00", "2640.00"])
        // Above 6,000 pounds there is none.
        #expect(try amounts(car(80_000, "2026-03-01", allowance: 100, isHeavy: true), 2026...2027) == ["80000.00", "0.00"])
    }

    @Test("only the part for the business counts, and for half or less the straight line")
    func partly() throws {
        // The example of the instructions for Form 4562: 60 percent of 12,200.
        #expect(try amounts(car(80_000, "2025-03-01", use: 60), 2025...2026) == ["7320.00", "11760.00"])
        #expect(try amounts(car(80_000, "2026-03-01", atOnce: 30_000, allowance: 100, use: 50), 2026...2028) == ["4000.00", "8000.00", "5950.00"])
        #expect(try amounts(car(20_000, "2026-03-01", atOnce: 5_000, use: 80, isHeavy: true), 2026...2027) == ["7200.00", "3520.00"])
        // Sold: half of a year, as far as the limit goes.
        #expect(try amounts(car(50_000, "2026-03-01", until: "2027-06-01"), 2026...2028) == ["10000.00", "8000.00", "0.00"])
        for quarter in 0...4 { #expect(Depreciation.evenRates(quarter: quarter).reduce(0, +) == 10_000) }
    }

    @Test("sold, what was written off comes back first")
    func sales() throws {
        func sale(_ asset: DepreciatedAsset, for price: Int64, costs: Int64 = 0) throws -> [String] {
            var asset = asset
            (asset.soldFor, asset.saleCosts) = (try Money(num: price, denom: 1), try Money(num: costs, denom: 1))
            let part = try #require(Depreciation(of: [asset], in: Int(asset.until?.prefix(4) ?? "") ?? 0).parts[asset.id])
            let sale = try #require(try DepreciationSale(of: asset, writtenOff: Money.add(part.before, part.now)))
            return try [sale.basis, sale.gain, sale.usual, sale.building, sale.rest].map { try $0.formatted(fraction: 100) } + [sale.isShort ? "short" : "long"]
        }
        // 2,000 and 1,600 were written off, so 6,400 is left.
        #expect(try sale(asset(10_000, "2025-03-01", .five, until: "2026-04-01"), for: 8_000) == ["6400.00", "1600.00", "1600.00", "0.00", "0.00", "long"])
        #expect(try sale(asset(10_000, "2025-03-01", .five, until: "2026-04-01"), for: 11_000, costs: 100) == ["6500.00", "4500.00", "3600.00", "0.00", "900.00", "long"])
        #expect(try sale(asset(10_000, "2025-03-01", .five, until: "2026-04-01"), for: 0) == ["6400.00", "-6400.00", "0.00", "0.00", "-6400.00", "long"])
        #expect(try sale(asset(10_000, "2025-03-01", .five, until: "2026-03-01"), for: 7_000) == ["6400.00", "600.00", "600.00", "0.00", "0.00", "short"])
        // Nothing of a house is usual income.
        #expect(try sale(asset(160_000, "2025-06-15", .home, until: "2026-09-20"), for: 200_000) == ["152727.20", "47272.80", "0.00", "7272.80", "40000.00", "long"])
        // Of a car only the part for the business.
        #expect(try sale(car(50_000, "2026-03-01", until: "2027-06-01", use: 60), for: 40_000) == ["19200.00", "4800.00", "4800.00", "0.00", "0.00", "long"])
        #expect(try DepreciationSale(of: asset(10_000, "2025-03-01", .five, until: "2026-04-01"), writtenOff: .zero) == nil)
    }

    @Test("section 179 has a limit for the year, which shrinks")
    func limits() throws {
        #expect(try DepreciationLimits.exceeded(by: [asset(3_000_000, "2026-03-01", .seven, atOnce: 2_560_000)], in: 2026) == nil)
        #expect(try DepreciationLimits.exceeded(by: [asset(3_000_000, "2025-03-01", .seven, atOnce: 2_560_000)], in: 2025)?.formatted(fraction: 100) == "2500000.00")
        #expect(try DepreciationLimits.exceeded(by: [asset(4_100_000, "2026-03-01", .seven, atOnce: 2_560_000)], in: 2026)?.formatted(fraction: 100) == "2550000.00")
        #expect(try DepreciationLimits.exceeded(by: [asset(9_000_000, "2026-03-01", .seven, atOnce: 1)], in: 2026) == .zero)
        #expect(DepreciationLimits.atOnce(in: 2026)?.heavy == 32_000 && DepreciationLimits.atOnce(in: 2030) == DepreciationLimits.atOnce(in: 2026))
    }

    @Test("the straight line counts from the month in which it came")
    func straight() throws {
        #expect(try amounts(asset(1_200, "2026-04-10", .straight, years: 1), 2026...2028) == ["900.00", "300.00", "0.00"])
        #expect(try amounts(asset(1_200, "2026-04-10", .straight, years: 1, until: "2026-07-20"), 2026...2027) == ["300.00", "0.00"])
        #expect(try amounts(asset(1_000, "2026-01-01", .straight, years: 3), 2026...2028) == ["333.33", "333.34", "333.33"])
    }
}
