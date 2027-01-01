// SPDX-License-Identifier: AGPL-3.0-only

/// How the cost of something becomes an expense over the years.
public enum DepreciationKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The classes of the American tax rules (MACRS), by their years.
    case five = "5", seven = "7", fifteen = "15", home = "27.5", building = "39"
    /// A car, a van or a truck. It is in the class of five years, with limits of its own.
    case vehicle
    /// The same each month, over years of one's own. It works in every country.
    case straight

    public var id: Self { self }
    /// Buildings go by the month, and nothing of them can be written off at once.
    public var isBuilding: Bool { self == .home || self == .building }
    public var isAmerican: Bool { self != .straight }
}

/// Something that is written off over the years. It stands beside the book, as a GnuCash file has no place for it.
public struct DepreciatedAsset: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Guid
    public var name: String
    /// Without land, which is never written off.
    public var cost: Money
    /// The day from which it was ready for use, `YYYY-MM-DD`.
    public var since: String
    public var kind: DepreciationKind
    /// Only for the straight line.
    public var years: Int
    /// What section 179 takes off in the first year.
    public var atOnce: Money
    /// The special allowance of the first year, in percent of what section 179 leaves.
    public var allowance: Int
    /// The day it was sold or given up.
    public var until: String?
    public var expense: Guid
    /// Where what was written off adds up.
    public var writtenOff: Guid
    /// Only for a vehicle: how much of its use is for the business, in percent. Nil is all of it.
    public var use: Int?
    /// Only for a vehicle: it weighs more than 6,000 pounds, so that there is no limit for each year.
    public var isHeavy: Bool?

    /// What came in for it, and what the sale cost. Nil as long as nobody said it.
    public var soldFor: Money?
    public var saleCosts: Money?

    /// What the business uses of it, from 0 to 100.
    public var share: Int { kind == .vehicle ? min(max(use ?? 100, 0), 100) : 100 }

    public init(
        id: Guid, name: String, cost: Money, since: String, kind: DepreciationKind, years: Int = 10, atOnce: Money = .zero, allowance: Int = 0, until: String? = nil,
        expense: Guid, writtenOff: Guid, use: Int? = nil, isHeavy: Bool? = nil
    ) {
        (self.id, self.name, self.cost, self.since, self.kind, self.years) = (id, name, cost, since, kind, years)
        (self.atOnce, self.allowance, self.until, self.expense, self.writtenOff) = (atOnce, allowance, until, expense, writtenOff)
        (self.use, self.isHeavy) = (use, isHeavy)
    }
}
