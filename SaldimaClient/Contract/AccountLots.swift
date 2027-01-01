// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Which entries of an account belong together. An amount is in the account's own unit: money, or a number of shares.
public struct GetLots: ToolCall, Equatable {
    public static let name = "get_lots"

    public let account: Guid

    public init(_ account: Guid) { self.account = account }

    public struct Side: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let transaction: Guid
        public let day: Day
        public let text: String
        public let amount: String

        public init(id: Guid, transaction: Guid, day: Day, text: String, amount: String) { (self.id, self.transaction, self.day, self.text, self.amount) = (id, transaction, day, text, amount) }
    }

    public struct Lot: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let title: String
        public let notes: String
        /// Of an invoice, a bill or something paid ahead. It is only to look at.
        public let isOfBusiness: Bool
        public let isClosed: Bool
        public let balance: String
        public let sides: [Side]

        public init(id: Guid, title: String, notes: String, isOfBusiness: Bool, isClosed: Bool, balance: String, sides: [Side]) {
            (self.id, self.title, self.notes, self.isOfBusiness, self.isClosed, self.balance, self.sides) = (id, title, notes, isOfBusiness, isClosed, balance, sides)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// Nil for shares.
        public let currency: String?
        public let lots: [Lot]
        public let loose: [Side]

        public init(currency: String?, lots: [Lot], loose: [Side]) { (self.currency, self.lots, self.loose) = (currency, lots, loose) }
    }
}

/// A new one without an id.
public struct SaveLot: ToolCall, Equatable {
    public static let name = "save_lot"

    public let account: Guid
    public let id: Guid?
    public let title: String
    public let notes: String

    public init(in account: Guid, id: Guid?, title: String, notes: String) { (self.account, self.id, self.title, self.notes) = (account, id, title, notes) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

public struct DeleteLot: ToolCall, Equatable {
    public static let name = "delete_lot"

    public let account: Guid
    public let id: Guid

    public init(_ id: Guid, in account: Guid) { (self.id, self.account) = (id, account) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Into a lot, or out of the one that it is in.
public struct PutIntoLot: ToolCall, Equatable {
    public static let name = "put_into_lot"

    public let side: Guid
    public let account: Guid
    public let lot: Guid?

    public init(_ side: Guid, in account: Guid, lot: Guid?) { (self.side, self.account, self.lot) = (side, account, lot) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
