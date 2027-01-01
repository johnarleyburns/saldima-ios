// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What is written off over the years, and how much of it in one year.
public struct ListAssets: ToolCall, Equatable {
    public static let name = "list_assets"

    public let year: Int

    public init(_ year: Int) { self.year = year }

    /// The lines of Form 4797.
    public struct Sale: Codable, Equatable, Sendable {
        public let price: Amount, cost: Amount, writtenOff: Amount, basis: Amount, gain: Amount
        /// Comes back as usual income.
        public let usual: Amount
        /// Of a building, taxed at no more than 25 percent.
        public let building: Amount
        public let rest: Amount
        public let isShort: Bool

        public init(price: Amount, cost: Amount, writtenOff: Amount, basis: Amount, gain: Amount, usual: Amount, building: Amount, rest: Amount, isShort: Bool) {
            (self.price, self.cost, self.writtenOff, self.basis, self.gain) = (price, cost, writtenOff, basis, gain)
            (self.usual, self.building, self.rest, self.isShort) = (usual, building, rest, isShort)
        }
    }

    public struct Card: Codable, Equatable, Identifiable, Sendable {
        public let asset: DepreciatedAsset
        /// In all the years before.
        public let before: Amount
        public let now: Amount
        /// With this year.
        public let sum: Amount

        /// Only in the year in which it was sold.
        public let sale: Sale?

        public var id: Guid { asset.id }

        public init(asset: DepreciatedAsset, before: Amount, now: Amount, sum: Amount, sale: Sale? = nil) {
            (self.asset, self.before, self.now, self.sum, self.sale) = (asset, before, now, sum, sale)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let assets: [Card]
        public let total: Amount
        /// What the book has for the year already. Nil without an entry.
        public let entered: Amount?
        /// The tables for a year in which most came late count.
        public let isMidQuarter: Bool

        public init(currency: String, assets: [Card], total: Amount, entered: Amount?, isMidQuarter: Bool) {
            (self.currency, self.assets, self.total, self.entered, self.isMidQuarter) = (currency, assets, total, entered, isMidQuarter)
        }
    }
}

public struct SaveAsset: ToolCall, Equatable {
    public static let name = "save_asset"

    public let asset: DepreciatedAsset

    public init(_ asset: DepreciatedAsset) { self.asset = asset }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// What the book has of it stays.
public struct DeleteAsset: ToolCall, Equatable {
    public static let name = "delete_asset"

    public let id: Guid

    public init(_ id: Guid) { self.id = id }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// One entry on the last day of the year. One that is there already is replaced.
public struct EnterDepreciation: ToolCall, Equatable {
    public static let name = "enter_depreciation"

    public let year: Int

    public init(_ year: Int) { self.year = year }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
