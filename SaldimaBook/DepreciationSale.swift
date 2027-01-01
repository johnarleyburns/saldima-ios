// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What is left to tax when something that was written off is sold or given up, in the order of part III of Form 4797.
public struct DepreciationSale: Equatable, Sendable {
    /// Line 20, line 21 with the costs of the sale, line 22 and line 23. Of a vehicle only the part for the business.
    public let price: Money, cost: Money, writtenOff: Money, basis: Money
    /// Line 24. Less than zero for a loss.
    public let gain: Money
    /// What was written off comes back as usual income: section 1245, line 25b. For a year or less it is all of the gain or loss, in part II.
    public let usual: Money
    /// Of a building: what was written off, taxed at no more than 25 percent.
    public let building: Money
    /// Gain or loss of section 1231, in part I.
    public let rest: Money
    /// For a year or less.
    public let isShort: Bool

    /// Nil as long as nobody said that it is gone and what came in for it.
    public init?(of asset: DepreciatedAsset, writtenOff: Money) throws {
        guard let until = asset.until, let price = asset.soldFor else { return nil }
        func share(_ amount: Money) throws -> Money { try Money.multiply(amount, Money(num: Int64(asset.share), denom: 100).normalized()).roundedHalfUp(toFraction: 100).normalized() }
        func less(_ left: Money, _ right: Money) throws -> Money { try Money.subtract(left, right).normalized() }
        self.price = try share(price)
        cost = try share(Money.add(asset.cost, asset.saleCosts ?? .zero))
        self.writtenOff = writtenOff.normalized()
        basis = try less(cost, writtenOff)
        gain = try less(self.price, basis)
        isShort = Self.isShort(asset.since, until)
        if isShort {
            (usual, building, rest) = (gain, .zero, .zero)
        } else {
            let back = gain.num <= 0 ? Money.zero : try less(gain, writtenOff).num < 0 ? gain : writtenOff.normalized()
            (usual, building) = asset.kind.isBuilding ? (.zero, back) : (back, .zero)
            rest = try less(gain, back)
        }
    }

    /// The day itself does not count, so a year after it is still not more than a year.
    private static func isShort(_ since: String, _ until: String) -> Bool { until <= "\((Int(since.prefix(4)) ?? 0) + 1)\(since.dropFirst(4))" }
}
