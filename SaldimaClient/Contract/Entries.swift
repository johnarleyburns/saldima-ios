// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// The closed service never had these. Only the book on the phone answers them.

/// One side of an entry. All sides together come to zero; what goes into an
/// account is positive.
public struct EntrySide: Encodable, Equatable, Sendable {
    /// The one in the book, or nil for a new one.
    public let splitId: Guid?
    public let accountId: Guid
    /// In the currency of the transaction.
    public let amount: Amount
    /// In the account's own currency, where that is another one.
    public let quantity: Amount?
    public let memo: String

    public init(splitId: Guid? = nil, accountId: Guid, amount: Amount, quantity: Amount? = nil, memo: String = "") {
        self.quantity = quantity
        self.splitId = splitId
        self.accountId = accountId
        self.amount = amount
        self.memo = memo
    }
}

/// A new transaction.
public struct CreateEntry: ToolCall, Equatable {
    public static let name = "create_entry"

    /// Becomes the transaction's own, so sending it again changes nothing.
    public let id: Guid
    public let date: Day
    public let description: String
    public let number: String
    public let notes: String
    /// Nil for the book's own.
    public let currency: String?
    public let sides: [EntrySide]

    public init(
        id: Guid, date: Day, description: String, number: String = "", notes: String = "", currency: String? = nil, sides: [EntrySide]
    ) {
        self.currency = currency
        self.id = id
        self.date = date
        self.description = description
        self.number = number
        self.notes = notes
        self.sides = sides
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let transactionId: Guid

        public init(transactionId: Guid) { self.transactionId = transactionId }
    }
}

/// Changes a transaction. Nil keeps what is there.
public struct ChangeEntry: ToolCall, Equatable {
    public static let name = "change_entry"

    public let transactionId: Guid
    public let date: Day
    public let description: String
    public let number: String?
    public let notes: String?
    public let currency: String?
    /// All of them: one that is missing here is taken out.
    public let sides: [EntrySide]?

    public init(
        transactionId: Guid, date: Day, description: String, number: String? = nil, notes: String? = nil,
        currency: String? = nil, sides: [EntrySide]? = nil
    ) {
        self.currency = currency
        self.transactionId = transactionId
        self.date = date
        self.description = description
        self.number = number
        self.notes = notes
        self.sides = sides
    }

    public typealias Reply = CreateEntry.Reply
}

/// Takes a transaction out of the book. Its receipt photo stays among the files.
public struct DeleteEntry: ToolCall, Equatable {
    public static let name = "delete_entry"

    public let transactionId: Guid

    public init(transactionId: Guid) { self.transactionId = transactionId }

    public typealias Reply = CreateEntry.Reply
}

/// Enters the same as another one, with everything the other way round.
public struct ReverseEntry: ToolCall, Equatable {
    public static let name = "reverse_entry"

    public let transactionId: Guid
    public let date: Day

    public init(transactionId: Guid, date: Day) { (self.transactionId, self.date) = (transactionId, date) }

    public typealias Reply = CreateEntry.Reply
}

/// Keeps a transaction in the book, but lets it count for nothing.
public struct VoidEntry: ToolCall, Equatable {
    public static let name = "void_entry"

    public let transactionId: Guid
    public let reason: String

    public init(transactionId: Guid, reason: String) {
        self.transactionId = transactionId
        self.reason = reason
    }

    public typealias Reply = CreateEntry.Reply
}

/// Makes a voided transaction count again.
public struct UnvoidEntry: ToolCall, Equatable {
    public static let name = "unvoid_entry"

    public let transactionId: Guid

    public init(transactionId: Guid) { self.transactionId = transactionId }

    public typealias Reply = CreateEntry.Reply
}

/// An account in the book for a bank account or a card that is not in it yet.
public struct AddBankAccount: ToolCall, Equatable {
    public static let name = "add_bank_account"

    public let name: String
    public let isCard: Bool

    public init(name: String, isCard: Bool) {
        self.name = name
        self.isCard = isCard
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let accountId: Guid

        public init(accountId: Guid) { self.accountId = accountId }
    }
}

/// Links an entry to a page on the web, or takes the link off. A photo of a receipt is not one.
public struct SetLink: ToolCall, Equatable {
    public static let name = "set_link"

    public let transactionId: Guid
    /// Empty takes it off.
    public let link: String

    public init(transactionId: Guid, link: String) { (self.transactionId, self.link) = (transactionId, link) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
