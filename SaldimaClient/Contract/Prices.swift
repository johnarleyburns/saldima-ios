// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Something that accounts are kept in: a currency, a share or a fund.
public struct UnitCard: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// "CURRENCY", or the market of a share.
    public let space: String
    /// "EUR"
    public let code: String
    /// Empty for a currency. The phone knows their names in each language.
    public let name: String

    public init(space: String, code: String, name: String = "") { (self.space, self.code, self.name) = (space, code, name) }

    public var id: String { space + ":" + code }
    public var isCurrency: Bool { space == "CURRENCY" }
}

/// What one of a unit was worth on a day.
public struct PriceCard: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: Guid
    public var unit: UnitCard
    public var currency: UnitCard
    public var day: Day
    /// "1.1825", with as many decimals as there are. One that never ends is cut.
    public var value: String

    public init(id: Guid, unit: UnitCard, currency: UnitCard, day: Day, value: String) {
        (self.id, self.unit, self.currency, self.day, self.value) = (id, unit, currency, day, value)
    }
}

public struct ListPrices: ToolCall, Equatable {
    public static let name = "list_prices"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        /// The book's own currency first, and then what else is in it.
        public let units: [UnitCard]
        /// The newest first.
        public let prices: [PriceCard]
        /// The book keeps trading accounts.
        public let hasTrading: Bool

        public init(units: [UnitCard], prices: [PriceCard], hasTrading: Bool = false) { (self.units, self.prices, self.hasTrading) = (units, prices, hasTrading) }
    }
}

/// The option of a book that GnuCash calls "Use Trading Accounts".
public struct SetTrading: ToolCall, Equatable {
    public static let name = "set_trading"

    public let isOn: Bool

    public init(_ isOn: Bool) { self.isOn = isOn }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

public struct SavePrice: ToolCall, Equatable {
    public static let name = "save_price"

    public let price: PriceCard

    public init(_ price: PriceCard) { self.price = price }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

public struct DeletePrice: ToolCall, Equatable {
    public static let name = "delete_price"

    public let id: Guid

    public init(_ id: Guid) { self.id = id }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Many at once, up to a day.
public struct DeleteOldPrices: ToolCall, Equatable {
    public static let name = "delete_old_prices"

    public enum Keep: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, lastOfWeek, lastOfMonth, lastOfQuarter, lastOfYear
        public var id: Self { self }
    }

    public let to: Day
    /// Nil for all.
    public let unit: UnitCard?
    public let keep: Keep
    public let alsoTyped: Bool
    /// Only says how many there are.
    public let isTrial: Bool

    public init(to: Day, unit: UnitCard?, keep: Keep, alsoTyped: Bool, isTrial: Bool) {
        (self.to, self.unit, self.keep, self.alsoTyped, self.isTrial) = (to, unit, keep, alsoTyped, isTrial)
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let count: Int

        public init(count: Int) { self.count = count }
    }
}

/// What one unit of a currency was worth in another on a day, as a fraction.
public struct GetRate: ToolCall, Equatable {
    public static let name = "get_rate"

    public let from: String
    public let to: String
    public let day: Day

    public init(from: String, to: String, day: Day) { (self.from, self.to, self.day) = (from, to, day) }

    /// Both nil when the book has no price that says it.
    public struct Reply: Codable, Equatable, Sendable {
        public let num: Int64?
        public let denom: Int64?

        public init(num: Int64?, denom: Int64?) { (self.num, self.denom) = (num, denom) }
    }
}

/// What can be looked up online, and how old its price is.
public struct ListQuotes: ToolCall, Equatable {
    public static let name = "list_quotes"

    public init() {}

    public struct Unit: Codable, Equatable, Hashable, Identifiable, Sendable {
        public let unit: UnitCard
        public let isOn: Bool
        /// The book has some of it now.
        public let isHeld: Bool
        public let latest: Day?

        public var id: String { unit.id }

        public init(unit: UnitCard, isOn: Bool, isHeld: Bool, latest: Day?) { (self.unit, self.isOn, self.isHeld, self.latest) = (unit, isOn, isHeld, latest) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let units: [Unit]

        public init(currency: String, units: [Unit]) { (self.currency, self.units) = (currency, units) }
    }
}

/// "Get Online Quotes" of a share in GnuCash.
public struct SetQuoted: ToolCall, Equatable {
    public static let name = "set_quoted"

    public let unit: UnitCard
    public let isOn: Bool

    public init(_ unit: UnitCard, _ isOn: Bool) { (self.unit, self.isOn) = (unit, isOn) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Prices from a service. One that a person typed for the same day stays.
public struct SaveQuotes: ToolCall, Equatable {
    public static let name = "save_quotes"

    public struct Quote: Codable, Equatable, Sendable {
        public let unit: UnitCard
        public let currency: String
        public let day: Day
        public let value: String

        public init(unit: UnitCard, currency: String, day: Day, value: String) { (self.unit, self.currency, self.day, self.value) = (unit, currency, day, value) }
    }

    public let quotes: [Quote]

    public init(_ quotes: [Quote]) { self.quotes = quotes }

    public struct Reply: Codable, Equatable, Sendable {
        public let count: Int

        public init(count: Int) { self.count = count }
    }
}
