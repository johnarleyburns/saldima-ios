// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What closing the books on a day would move into equity, and when it was done before.
public struct GetYearClosing: ToolCall, Equatable {
    public static let name = "get_year_closing"

    public let on: Day

    public init(on: Day) { self.on = on }

    /// All income or all expenses in one currency.
    public struct Part: Codable, Equatable, Sendable {
        public let isIncome: Bool
        public let currency: String
        /// Positive for what was earned, and for what was spent.
        public let amount: Amount

        public init(isIncome: Bool, currency: String, amount: Amount) { (self.isIncome, self.currency, self.amount) = (isIncome, currency, amount) }
    }

    public struct Past: Codable, Equatable, Sendable {
        public let day: Day
        public let words: String
        public let income: Guid?
        public let expenses: Guid?

        public init(day: Day, words: String, income: Guid?, expenses: Guid?) { (self.day, self.words, self.income, self.expenses) = (day, words, income, expenses) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let parts: [Part]
        /// The latest first.
        public let past: [Past]

        public init(parts: [Part], past: [Past]) { (self.parts, self.past) = (parts, past) }
    }
}

/// Writes the entries that do it. Nothing else changes, and nothing is locked.
public struct CloseYear: ToolCall, Equatable {
    public static let name = "close_year"

    public let on: Day
    /// The equity accounts that income and expenses go to. They may be the same.
    public let income: Guid
    public let expenses: Guid
    public let words: String

    public init(on: Day, income: Guid, expenses: Guid, words: String) { (self.on, self.income, self.expenses, self.words) = (on, income, expenses, words) }

    public typealias Reply = GetYearClosing.Reply
}

/// Deletes the entries that closed the books on a day.
public struct ReopenYear: ToolCall, Equatable {
    public static let name = "reopen_year"

    public let on: Day

    public init(on: Day) { self.on = on }

    public typealias Reply = GetYearClosing.Reply
}
