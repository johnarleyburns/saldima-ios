// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// The closed service never had these. Only the book on the phone answers them.

/// The lines of a bank's own file, to be reviewed like those of a bank service.
public struct AddStatement: ToolCall, Equatable {
    public static let name = "add_statement"

    public struct Line: Encodable, Equatable, Sendable {
        public let date: Day
        /// What the account gets.
        public let amount: Amount
        public let text: String

        public init(date: Day, amount: Amount, text: String) {
            self.date = date
            self.amount = amount
            self.text = text
        }
    }

    public struct Balance: Encodable, Equatable, Sendable {
        public let on: Day
        public let amount: Amount

        public init(on: Day, amount: Amount) {
            self.on = on
            self.amount = amount
        }
    }

    public let accountId: Guid
    public let lines: [Line]
    /// Before the first line, on the first day.
    public let opening: Balance?
    public let balance: Balance?
    /// Kept beside the book as it is.
    public let file: Data
    public let fileName: String

    public init(accountId: Guid, lines: [Line], opening: Balance? = nil, balance: Balance?, file: Data, fileName: String) {
        self.accountId = accountId
        self.lines = lines
        self.opening = opening
        self.balance = balance
        self.file = file
        self.fileName = fileName
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// Now waiting for review.
        public let new: Int
        /// Came before, in another file or from the bank service.
        public let known: Int

        public init(new: Int, known: Int) {
            self.new = new
            self.known = known
        }
    }
}

/// What a statement of one account is compared with.
public struct GetReconciliation: ToolCall, Equatable {
    public static let name = "get_reconciliation"

    public let accountId: Guid
    /// The day of the statement.
    public let through: Day
    /// With the accounts inside that are kept in the same. Nil is what the book says about it.
    public let inside: Bool?

    public init(accountId: Guid, through: Day, inside: Bool? = nil) {
        self.accountId = accountId
        self.through = through
        self.inside = inside
    }

    public struct Line: Codable, Equatable, Identifiable, Sendable {
        public let transactionId: Guid
        public let splitId: Guid
        public let date: Day
        public let description: String
        public let amount: Amount
        /// The bank has it: it was matched or imported, or marked before.
        public let cleared: Bool

        public init(
            transactionId: Guid, splitId: Guid, date: Day, description: String, amount: Amount, cleared: Bool
        ) {
            self.transactionId = transactionId
            self.splitId = splitId
            self.date = date
            self.description = description
            self.amount = amount
            self.cleared = cleared
        }

        public var id: Guid { splitId }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let creditNormal: Bool
        /// Everything that was reconciled before.
        public let starting: Amount
        /// The day up to which that was.
        public let lastReconciled: Day?
        /// What is not reconciled yet, oldest first.
        public let lines: [Line]
        /// The last balance that the bank itself gave in a file.
        public let bankBalance: Amount?
        public let bankBalanceOn: Day?
        /// Whether the accounts inside are in it. Nil when there are none.
        public let inside: Bool?

        public init(
            currency: String, creditNormal: Bool, starting: Amount, lastReconciled: Day?, lines: [Line],
            bankBalance: Amount?, bankBalanceOn: Day?, inside: Bool? = nil
        ) {
            self.inside = inside
            self.currency = currency
            self.creditNormal = creditNormal
            self.starting = starting
            self.lastReconciled = lastReconciled
            self.lines = lines
            self.bankBalance = bankBalance
            self.bankBalanceOn = bankBalanceOn
        }
    }
}

/// Finishes a statement, or keeps the ticks for later.
public struct Reconcile: ToolCall, Equatable {
    public static let name = "reconcile"

    public let accountId: Guid
    public let through: Day
    /// What the statement says. Not needed for later.
    public let ending: Amount?
    public let splitIds: [Guid]
    public let finish: Bool
    public let inside: Bool?

    public init(accountId: Guid, through: Day, ending: Amount?, splitIds: [Guid], finish: Bool, inside: Bool? = nil) {
        self.inside = inside
        self.accountId = accountId
        self.through = through
        self.ending = ending
        self.splitIds = splitIds
        self.finish = finish
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let changed: Int

        public init(changed: Int) { self.changed = changed }
    }
}
