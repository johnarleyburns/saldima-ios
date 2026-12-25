// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// The closed service never had these. Only the book on the phone answers them.

/// Moves an amount from one account to another. Every expense, income and
/// transfer comes down to this.
public struct CreateEntry: ToolCall, Equatable {
    public static let name = "create_entry"

    /// Becomes the transaction's own, so sending it again changes nothing.
    public let id: Guid
    public let date: Day
    public let description: String
    public let amount: Amount
    public let from: Guid
    public let to: Guid

    public init(id: Guid, date: Day, description: String, amount: Amount, from: Guid, to: Guid) {
        self.id = id
        self.date = date
        self.description = description
        self.amount = amount
        self.from = from
        self.to = to
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let transactionId: Guid

        public init(transactionId: Guid) { self.transactionId = transactionId }
    }
}

/// Changes a transaction. What is not named stays as it is.
public struct ChangeEntry: ToolCall, Equatable {
    public static let name = "change_entry"

    public struct Side: Encodable, Equatable, Sendable {
        public let splitId: Guid
        public let accountId: Guid
        public let amount: Amount

        public init(splitId: Guid, accountId: Guid, amount: Amount) {
            self.splitId = splitId
            self.accountId = accountId
            self.amount = amount
        }
    }

    public let transactionId: Guid
    public let date: Day
    public let description: String
    public let sides: [Side]

    public init(transactionId: Guid, date: Day, description: String, sides: [Side] = []) {
        self.transactionId = transactionId
        self.date = date
        self.description = description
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
