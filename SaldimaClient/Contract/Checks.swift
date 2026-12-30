// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A payment out of a bank account, with all that can stand on its check.
public struct CheckCard: Codable, Equatable, Identifiable, Sendable {
    public struct Side: Codable, Equatable, Sendable {
        /// "Expenses:Office"
        public let account: String
        public let memo: String
        public let amount: Amount

        public init(account: String, memo: String, amount: Amount) { (self.account, self.memo, self.amount) = (account, memo, amount) }
    }

    /// The transaction.
    public let id: Guid
    public let day: Day
    public let payee: String
    public let number: String
    public let notes: String
    public let memo: String
    public let action: String
    /// Positive.
    public let amount: Amount
    public let currency: String
    /// From the vendor or customer of that name, without the name.
    public let address: [String]
    /// All but the one of the bank.
    public let sides: [Side]

    public init(
        id: Guid, day: Day, payee: String, number: String, notes: String, memo: String, action: String, amount: Amount, currency: String, address: [String], sides: [Side]
    ) {
        (self.id, self.day, self.payee, self.number, self.notes, self.memo) = (id, day, payee, number, notes, memo)
        (self.action, self.amount, self.currency, self.address, self.sides) = (action, amount, currency, address, sides)
    }
}

/// How checks are printed. It is kept with the book.
public struct CheckChoices: Codable, Equatable, Sendable {
    public enum DateStyle: String, Codable, CaseIterable, Sendable { case local, american, british, european, iso, words, pattern }

    public var layout = CheckLayout.usual[0].id
    public var place = 0
    public var dates = DateStyle.local
    /// "%B %d, %Y", as in GnuCash.
    public var pattern = "%m/%d/%Y"
    /// For a printer that takes the paper in a little off, in points.
    public var right = 0.0
    public var down = 0.0
    /// Layouts that somebody made or took in.
    public var own: [CheckLayout] = []

    public init() {}
}

/// The latest payments of an account, or one of them.
public struct GetChecks: ToolCall, Equatable {
    public static let name = "get_checks"

    public let account: Guid?
    public let transaction: Guid?

    public init(account: Guid) { (self.account, transaction) = (account, nil) }
    public init(transaction: Guid) { (account, self.transaction) = (nil, transaction) }

    public struct Reply: Codable, Equatable, Sendable {
        public let checks: [CheckCard]
        public let choices: CheckChoices

        public init(checks: [CheckCard], choices: CheckChoices) { (self.checks, self.choices) = (checks, choices) }
    }
}

public struct SaveCheckChoices: ToolCall, Equatable {
    public static let name = "save_check_choices"

    public let choices: CheckChoices

    public init(choices: CheckChoices) { self.choices = choices }

    public struct Reply: Codable, Equatable, Sendable {
        public let choices: CheckChoices

        public init(choices: CheckChoices) { self.choices = choices }
    }
}
