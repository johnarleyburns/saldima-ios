// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The most that the American tax office lets somebody write off in a year. A year that is not known yet has the numbers of the last one that is.
public enum DepreciationLimits {
    /// Of section 179, for everything that came in the year: the most, the sum from which it shrinks, and the most for a heavy SUV.
    public struct AtOnce: Equatable, Sendable {
        public let most: Int64, shrinksFrom: Int64, heavy: Int64
    }

    public static func atOnce(in year: Int) -> AtOnce? {
        guard year >= 2018 else { return nil }
        let (most, from, heavy): (Int64, Int64, Int64) = switch year {
        case 2018: (1_000_000, 2_500_000, 25_000)
        case 2019: (1_020_000, 2_550_000, 25_500)
        case 2020: (1_040_000, 2_590_000, 25_900)
        case 2021: (1_050_000, 2_620_000, 26_200)
        case 2022: (1_080_000, 2_700_000, 27_000)
        case 2023: (1_160_000, 2_890_000, 28_900)
        case 2024: (1_220_000, 3_050_000, 30_500)
        case 2025: (2_500_000, 4_000_000, 31_300)
        default: (2_560_000, 4_090_000, 32_000)
        }
        return .init(most: most, shrinksFrom: from, heavy: heavy)
    }

    /// For a car of up to 6,000 pounds that came in this year: the first, the second, the third and every later year. The special allowance adds 8,000 to the first.
    static func car(from year: Int) -> [Int64]? {
        switch year {
        case ..<2018: nil
        case 2018: [10_000, 16_000, 9_600, 5_760]
        case 2019, 2020: [10_100, 16_100, 9_700, 5_760]
        case 2021: [10_200, 16_400, 9_800, 5_860]
        case 2022: [11_200, 18_000, 10_800, 6_460]
        case 2023: [12_200, 19_500, 11_700, 6_960]
        case 2024: [12_400, 19_800, 11_900, 7_160]
        case 2025: [12_200, 19_600, 11_800, 7_060]
        default: [12_300, 19_800, 11_900, 7_160]
        }
    }

    /// What section 179 may take of all that came in the year. Nil without a known limit, and when it is not more than that.
    public static func exceeded(by assets: [DepreciatedAsset], in year: Int) throws -> Money? {
        guard let limit = atOnce(in: year) else { return nil }
        var all = Money.zero, taken = Money.zero
        for asset in assets where asset.kind.isAmerican && !asset.kind.isBuilding && asset.since.hasPrefix("\(year)-") {
            all = try Money.add(all, asset.cost)
            taken = try Money.add(taken, asset.atOnce)
        }
        let over = try Money.subtract(all, Money(num: limit.shrinksFrom, denom: 1)), most = try Money(num: limit.most, denom: 1)
        let allowed = over.num > 0 ? try Money.subtract(most, over) : most
        guard try Money.subtract(taken, allowed).num > 0 else { return nil }
        return allowed.num > 0 ? allowed.normalized() : .zero
    }
}
