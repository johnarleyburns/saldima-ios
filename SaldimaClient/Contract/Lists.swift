// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A list of the book as a table for other programs.
public struct ExportList: ToolCall, Equatable {
    public static let name = "export_list"

    public enum List: String, Codable, CaseIterable, Sendable { case accounts, entries, shortEntries }

    public let list: List
    public let from: Day?
    public let to: Day?

    public init(_ list: List, from: Day? = nil, to: Day? = nil) { (self.list, self.from, self.to) = (list, from, to) }

    public struct Reply: Codable, Equatable, Sendable {
        public let csv: String
        public let count: Int

        public init(csv: String, count: Int) { (self.csv, self.count) = (csv, count) }
    }
}

/// A GnuCash file with the accounts of the book and nothing else, to start another book with.
public struct ExportAccounts: ToolCall, Equatable {
    public static let name = "export_accounts"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let file: Data

        public init(file: Data) { self.file = file }
    }
}

/// The whole book as the SQLite file that desktop GnuCash can work in, too.
public struct ExportDatabase: ToolCall, Equatable {
    public static let name = "export_database"

    public init() {}

    public typealias Reply = ExportAccounts.Reply
}

/// Reads a list from a table, and puts it into the book unless it is only a trial.
public struct TakeList: ToolCall, Equatable {
    public static let name = "take_list"

    public enum List: String, Codable, CaseIterable, Sendable { case accounts, entries, prices, customers, vendors }

    public let list: List
    public let file: Data
    public let dayFirst: Bool
    /// What the prices are of, when the file does not say it.
    public let unit: UnitCard?
    public let replacesPrices: Bool
    public let isTrial: Bool
    /// For entries, which say by their name what they are, too.
    public var fileName = ""
    /// Where somebody wants what the file calls by these names.
    public var accounts: [String: Guid] = [:]

    public init(_ list: List, file: Data, dayFirst: Bool, unit: UnitCard? = nil, replacesPrices: Bool = false, isTrial: Bool) {
        (self.list, self.file, self.dayFirst, self.unit, self.replacesPrices, self.isTrial) = (list, file, dayFirst, unit, replacesPrices, isTrial)
    }

    public struct Reply: Codable, Equatable, Sendable {
        public struct Row: Codable, Equatable, Sendable {
            public enum Fate: String, Codable, Sendable { case new, changed, same, unusable }

            public let title: String
            public let note: String
            public let fate: Fate

            public init(title: String, note: String, fate: Fate) { (self.title, self.note, self.fate) = (title, note, fate) }
        }

        /// An account or a category of the file, and the one of the book that it goes to.
        public struct Place: Codable, Equatable, Sendable {
            public let name: String
            public let account: Guid?
            /// "Expenses:Auto:Fuel", when it is made.
            public let newPath: String?

            public init(name: String, account: Guid?, newPath: String?) { (self.name, self.account, self.newPath) = (name, account, newPath) }
        }

        public let rows: [Row]
        public let asksForDates: Bool
        /// What there is to choose from. Empty when the file says it.
        public let units: [UnitCard]
        public var places: [Place] = []

        public init(rows: [Row], asksForDates: Bool, units: [UnitCard]) { (self.rows, self.asksForDates, self.units) = (rows, asksForDates, units) }
    }
}
