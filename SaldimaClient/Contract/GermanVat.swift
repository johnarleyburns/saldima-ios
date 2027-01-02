// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The German advance return for value added tax, for a month or a quarter.
public struct RunGermanVat: ToolCall, Equatable {
    public static let name = "run_german_vat"

    public let from: Day
    public let to: Day

    public init(from: Day, to: Day) { (self.from, self.to) = (from, to) }

    public struct Part: Codable, Equatable, Sendable {
        public let id: Guid
        public let name: String
        public let amount: Amount

        public init(id: Guid, name: String, amount: Amount) { (self.id, self.name, self.amount) = (id, name, amount) }
    }

    public struct Row: Codable, Equatable, Sendable {
        /// The number of the field on the form.
        public let number: String
        public let section: String
        public let name: String
        /// Without tax. Nil for a field that is a tax itself.
        public let base: Amount?
        public let tax: Amount?
        /// With the usual rate, as no account has the tax.
        public let isWorkedOut: Bool
        public let accounts: [Part]

        public init(number: String, section: String, name: String, base: Amount?, tax: Amount?, isWorkedOut: Bool, accounts: [Part]) {
            (self.number, self.section, self.name, self.base, self.tax, self.isWorkedOut, self.accounts) = (number, section, name, base, tax, isWorkedOut, accounts)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let rows: [Row]
        public let tax: Amount, input: Amount
        /// What is left to pay, or comes back when it is negative.
        public let due: Amount
        /// For the program Winston, as GnuCash writes it. Nil for other times than a month or a quarter.
        public let xml: String?
        /// Somebody said where an account belongs.
        public let hasPlaces: Bool

        public init(currency: String, rows: [Row], tax: Amount, input: Amount, due: Amount, xml: String?, hasPlaces: Bool) {
            (self.currency, self.rows, self.tax, self.input, self.due, self.xml, self.hasPlaces) = (currency, rows, tax, input, due, xml, hasPlaces)
        }
    }
}

/// On which field of it each account is, and where its name says it should be.
public struct GetVatPlaces: ToolCall, Equatable {
    public static let name = "get_vat_places"

    public init() {}

    public struct Account: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let name: String
        public let path: String
        public let type: String
        public let number: String?
        public let guess: String?

        public init(id: Guid, name: String, path: String, type: String, number: String?, guess: String?) {
            (self.id, self.name, self.path, self.type, self.number, self.guess) = (id, name, path, type, number, guess)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let accounts: [Account]

        public init(accounts: [Account]) { self.accounts = accounts }
    }
}

/// An empty number takes the account off the return.
public struct SaveVatPlaces: ToolCall, Equatable {
    public static let name = "save_vat_places"

    public let numbers: [Guid: String]

    public init(_ numbers: [Guid: String]) { self.numbers = numbers }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
