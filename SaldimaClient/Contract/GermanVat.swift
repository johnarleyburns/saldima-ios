// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Which accounts count on the German return for value added tax, and for what.
public struct GetVatPlaces: ToolCall, Equatable {
    public static let name = "get_vat_places"

    public init() {}

    public struct Account: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let name: String
        public let path: String
        public let side: GetTaxReturn.Account.Side
        /// The number on the form, the Kennzahl. Nil for an account that is not on it.
        public let number: Int?

        public init(id: Guid, name: String, path: String, side: GetTaxReturn.Account.Side, number: Int?) { (self.id, self.name, self.path, self.side, self.number) = (id, name, path, side, number) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let accounts: [Account]

        public init(accounts: [Account]) { self.accounts = accounts }
    }
}

public struct SaveVatPlace: ToolCall, Equatable {
    public static let name = "save_vat_place"

    public let account: Guid
    /// Nil takes it off the form.
    public let number: Int?

    public init(_ account: Guid, number: Int?) { (self.account, self.number) = (account, number) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// The form for a month or a quarter, line by line.
public struct RunGermanVat: ToolCall, Equatable {
    public static let name = "run_german_vat"

    public let from: Day
    public let to: Day
    public let showsUnused: Bool

    public init(from: Day, to: Day, showsUnused: Bool = false) { (self.from, self.to, self.showsUnused) = (from, to, showsUnused) }

    public struct Part: Codable, Equatable, Sendable {
        public let id: Guid
        public let name: String
        public let amount: Amount

        public init(id: Guid, name: String, amount: Amount) { (self.id, self.name, self.amount) = (id, name, amount) }
    }

    public struct Row: Codable, Equatable, Sendable {
        /// Its place on the form.
        public let row: Int
        /// Nil for a sum.
        public let number: Int?
        public let base: Amount?
        public let tax: Amount?
        public let accounts: [Part]

        public init(row: Int, number: Int?, base: Amount?, tax: Amount?, accounts: [Part]) { (self.row, self.number, self.base, self.tax, self.accounts) = (row, number, base, tax, accounts) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// The form is in euros, whatever the book is in.
        public let currency: String
        public let rows: [Row]
        /// Entries that only clear tax accounts, which are not counted.
        public let cleared: Int
        /// Numbers of a base whose tax no account tells.
        public let incomplete: [Int]
        /// For the program Winston. Nil where the time is no month and no quarter.
        public let file: String?
        public let complete: Bool

        public init(currency: String, rows: [Row], cleared: Int, incomplete: [Int], file: String?, complete: Bool) {
            (self.currency, self.rows, self.cleared, self.incomplete, self.file, self.complete) = (currency, rows, cleared, incomplete, file, complete)
        }
    }
}
