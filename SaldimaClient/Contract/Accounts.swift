// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What an account should not have more or less of, as it is read: a debt is positive.
public struct AccountLimits: Codable, Equatable, Sendable {
    public var highest: Amount?
    public var lowest: Amount?
    /// Counts the accounts inside it too.
    public var includesInside: Bool

    public init(highest: Amount? = nil, lowest: Amount? = nil, includesInside: Bool = false) { (self.highest, self.lowest, self.includesInside) = (highest, lowest, includesInside) }
}

/// Everything that can be changed about an account.
public struct AccountCard: Codable, Equatable, Sendable {
    public var name: String
    /// "BANK", as GnuCash calls it.
    public var type: String
    /// Nil at the top.
    public var parentId: Guid?
    /// "EUR"
    public var unit: String
    public var code: String
    public var about: String
    public var notes: String
    /// Only groups others.
    public var isGroup: Bool
    public var isHidden: Bool
    public var color: AccountColor?
    public var limits: AccountLimits?
    /// For an account of shares.
    public var security: SecurityCard?

    public init(
        name: String = "", type: String, parentId: Guid? = nil, unit: String, code: String = "", about: String = "", notes: String = "", isGroup: Bool = false,
        isHidden: Bool = false, color: AccountColor? = nil, limits: AccountLimits? = nil, security: SecurityCard? = nil
    ) {
        (self.color, self.limits, self.security) = (color, limits, security)
        (self.name, self.type, self.parentId, self.unit) = (name, type, parentId, unit)
        (self.code, self.about, self.notes, self.isGroup, self.isHidden) = (code, about, notes, isGroup, isHidden)
    }
}

public struct GetAccount: ToolCall, Equatable {
    public static let name = "get_account"

    public let id: Guid

    public init(_ id: Guid) { self.id = id }

    public struct Reply: Codable, Equatable, Sendable {
        public let card: AccountCard
        /// Has entries, or something goes to it.
        public let isUsed: Bool
        public let isShares: Bool
        public let children: Int

        public init(card: AccountCard, isUsed: Bool, isShares: Bool, children: Int) {
            (self.card, self.isUsed, self.isShares, self.children) = (card, isUsed, isShares, children)
        }
    }
}

public struct SaveAccount: ToolCall, Equatable {
    public static let name = "save_account"

    /// Nil for a new one.
    public let id: Guid?
    public let card: AccountCard
    /// What a new one starts with. A debt is positive.
    public let opening: Amount?
    public let openedOn: Day?

    public init(id: Guid?, card: AccountCard, opening: Amount? = nil, openedOn: Day? = nil) {
        (self.id, self.card, self.opening, self.openedOn) = (id, card, opening, openedOn)
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let id: Guid

        public init(id: Guid) { self.id = id }
    }
}

/// Takes an account out of the book. The ones below it move up.
public struct RemoveAccount: ToolCall, Equatable {
    public static let name = "remove_account"

    public let id: Guid
    /// Where everything in it goes.
    public let other: Guid?

    public init(_ id: Guid, movingTo other: Guid? = nil) { (self.id, self.other) = (id, other) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Gives the accounts right inside another new numbers, in the order that they are in.
public struct NumberAccounts: ToolCall, Equatable {
    public static let name = "number_accounts"

    public let inside: Guid
    public let prefix: String
    public let interval: Int
    public let digits: Int

    public init(inside: Guid, prefix: String, interval: Int, digits: Int) {
        (self.inside, self.prefix, self.interval, self.digits) = (inside, prefix, interval, digits)
    }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Gives an account and all below it the same color or switches. Nil leaves a thing as it is.
public struct PassOnToAccounts: ToolCall, Equatable {
    public static let name = "pass_on_to_accounts"

    public let from: Guid
    public let changesColor: Bool
    /// Nil takes the color off.
    public let color: AccountColor?
    /// Otherwise only accounts without a color get one.
    public let replacesColors: Bool
    public let isGroup: Bool?
    public let isHidden: Bool?

    public init(from: Guid, changesColor: Bool = false, color: AccountColor? = nil, replacesColors: Bool = false, isGroup: Bool? = nil, isHidden: Bool? = nil) {
        (self.from, self.changesColor, self.color, self.replacesColors) = (from, changesColor, color, replacesColors)
        (self.isGroup, self.isHidden) = (isGroup, isHidden)
    }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
