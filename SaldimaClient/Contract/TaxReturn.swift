// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Which American tax return the book is for.
public enum TaxFilerKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case person = "F1040", partnership = "F1065", corporation = "F1120", smallCorporation = "F1120S", nobody = "Other"

    public var id: Self { self }
    /// Only for a person are the lines of the return known here.
    public var isBusiness: Bool { self == .partnership || self == .corporation || self == .smallCorporation }
}

/// Where an account goes on the return.
public struct TaxPlace: Codable, Equatable, Hashable, Sendable {
    /// The number of the line, as in "304", one of `TaxExtra`, or empty when only GnuCash knows that it is on the return.
    public var code: String
    /// Which one of several forms.
    public var copy: Int
    /// Who paid has the name of the account that this one is in.
    public var isFromParent: Bool

    public init(code: String, copy: Int = 1, isFromParent: Bool = false) { (self.code, self.copy, self.isFromParent) = (code, copy, isFromParent) }
}

/// Who files, and where each account goes.
public struct GetTaxReturn: ToolCall, Equatable {
    public static let name = "get_tax_return"

    public init() {}

    public struct Account: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let name: String
        public let path: String
        public let side: Side
        public let place: TaxPlace?

        /// What it has and owes stands only on the return of a company.
        public enum Side: String, Codable, CaseIterable, Sendable { case income, expenses, assets, debts }

        public var isIncome: Bool { side == .income }

        public init(id: Guid, name: String, path: String, side: Side, place: TaxPlace?) {
            (self.id, self.name, self.path, self.side, self.place) = (id, name, path, side, place)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let filer: String
        /// Nil when nobody said it.
        public let kind: TaxFilerKind?
        /// All of income and expenses, and for a company everything.
        public let accounts: [Account]
        public let settings: TaxSettings
        /// Houses and apartments that are rented out, by their numbers.
        public let houses: [RentalHouse]
        /// Accounts that can be an IRA or an HSA.
        public let assets: [Account]
        /// The one that a return is mostly about on this day.
        public let year: Int

        public init(filer: String, kind: TaxFilerKind?, accounts: [Account], settings: TaxSettings = .init(), houses: [RentalHouse] = [], assets: [Account] = [], year: Int) {
            self.assets = assets
            (self.filer, self.kind, self.accounts, self.settings, self.houses, self.year) = (filer, kind, accounts, settings, houses, year)
        }
    }
}

/// One with a number that is there already is replaced.
public struct SaveRentalHouse: ToolCall, Equatable {
    public static let name = "save_rental_house"

    public let house: RentalHouse

    public init(_ house: RentalHouse) { self.house = house }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Its accounts keep their number.
public struct DeleteRentalHouse: ToolCall, Equatable {
    public static let name = "delete_rental_house"

    public let number: Int

    public init(_ number: Int) { self.number = number }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// What the book is for on the return, and how a couple divides its business.
public struct SaveTaxSettings: ToolCall, Equatable {
    public static let name = "save_tax_settings"

    public let settings: TaxSettings

    public init(_ settings: TaxSettings) { self.settings = settings }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// A line for each account that has none, by its name. Nothing is changed.
public struct GuessTaxPlaces: ToolCall, Equatable {
    public static let name = "guess_tax_places"

    public init() {}

    public struct Guess: Codable, Equatable, Identifiable, Sendable {
        public let account: GetTaxReturn.Account
        /// Nil for one that is not on the return.
        public var place: TaxPlace?
        /// The name says it clearly. Otherwise somebody should look at it.
        public let isSure: Bool

        public var id: Guid { account.id }

        public init(account: GetTaxReturn.Account, place: TaxPlace?, isSure: Bool) { (self.account, self.place, self.isSure) = (account, place, isSure) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let guesses: [Guess]

        public init(guesses: [Guess]) { self.guesses = guesses }
    }
}

/// Many at once. Accounts that are not named keep what they have.
public struct SaveTaxPlaces: ToolCall, Equatable {
    public static let name = "save_tax_places"

    public let places: [Guid: TaxPlace]

    public init(_ places: [Guid: TaxPlace]) { self.places = places }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

public struct SaveTaxFiler: ToolCall, Equatable {
    public static let name = "save_tax_filer"

    public let filer: String
    public let kind: TaxFilerKind

    public init(_ filer: String, kind: TaxFilerKind) { (self.filer, self.kind) = (filer, kind) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

public struct SaveTaxPlace: ToolCall, Equatable {
    public static let name = "save_tax_place"

    public let account: Guid
    /// Nil takes it off the return.
    public let place: TaxPlace?

    public init(_ account: Guid, place: TaxPlace?) { (self.account, self.place) = (account, place) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

public struct TaxChoices: Codable, Equatable, Sendable {
    public var accounts: Set<Guid>?
    /// Payments for estimated taxes count for the year that they are for.
    public var movesEstimates = true
    public var showsUnused = false
    public var showsTransactions = false
    /// Other currencies count at the price of the last day, and not at that of each entry.
    public var countsAtEnd = false

    public init() {}
}

/// What goes on the return, line by line.
public struct RunTaxReturn: ToolCall, Equatable {
    public static let name = "run_tax_return"

    public let from: Day
    public let to: Day
    public let choices: TaxChoices

    public init(from: Day, to: Day, choices: TaxChoices = .init()) { (self.from, self.to, self.choices) = (from, to, choices) }

    public struct Entry: Codable, Equatable, Sendable {
        public let transaction: Guid
        public let day: Day
        public let number: String, description: String, notes: String, memo: String
        /// The names of the accounts on the other side.
        public let others: [String]
        public let amount: Amount

        public init(transaction: Guid, day: Day, number: String, description: String, notes: String, memo: String, others: [String], amount: Amount) {
            (self.transaction, self.day, self.number, self.description, self.notes) = (transaction, day, number, description, notes)
            (self.memo, self.others, self.amount) = (memo, others, amount)
        }
    }

    public struct Account: Codable, Equatable, Sendable {
        public let id: Guid
        public let name: String
        public let entries: [Entry]
        /// What was there before, where the balance stands on the form.
        public let before: Amount?
        public let total: Amount

        public init(id: Guid, name: String, entries: [Entry], before: Amount? = nil, total: Amount) {
            (self.id, self.name, self.entries, self.before, self.total) = (id, name, entries, before, total)
        }
    }

    public struct Payer: Codable, Equatable, Sendable {
        /// Nil for a line that names nobody.
        public let name: String?
        public let accounts: [Account]
        public let total: Amount

        public init(name: String?, accounts: [Account], total: Amount) { (self.name, self.accounts, self.total) = (name, accounts, total) }
    }

    public struct Line: Codable, Equatable, Sendable {
        public let code: String
        public let copy: Int
        public let payers: [Payer]
        public let total: Amount
        /// Its name is known.
        public let isKnown: Bool

        public init(code: String, copy: Int, payers: [Payer], total: Amount, isKnown: Bool) {
            (self.code, self.copy, self.payers, self.total, self.isKnown) = (code, copy, payers, total, isKnown)
        }
    }

    public struct Savings: Codable, Equatable, Sendable {
        public let kind: SavingsKind
        public let accounts: [Business.Part]
        public let total: Amount

        public init(kind: SavingsKind, accounts: [Business.Part], total: Amount) { (self.kind, self.accounts, self.total) = (kind, accounts, total) }
    }

    /// One Schedule C or E, with all that the form adds up.
    public struct Business: Codable, Equatable, Sendable {
        public struct Part: Codable, Equatable, Sendable {
            public let id: Guid
            public let name: String
            public let amounts: [Amount]

            public init(id: Guid, name: String, amounts: [Amount]) { (self.id, self.name, self.amounts) = (id, name, amounts) }
        }

        public struct Row: Codable, Equatable, Sendable {
            /// As in "24b", or empty for one of the other expenses.
            public let line: String
            public let name: String
            /// One, or the whole and the shares of both.
            public let amounts: [Amount]
            public let accounts: [Part]
            public let isSum: Bool

            public init(line: String, name: String, amounts: [Amount], accounts: [Part], isSum: Bool) {
                (self.line, self.name, self.amounts, self.accounts, self.isSum) = (line, name, amounts, accounts, isSum)
            }
        }

        public struct Section: Codable, Equatable, Sendable {
            public let part: String
            public let rows: [Row]

            public init(part: String, rows: [Row]) { (self.part, self.rows) = (part, rows) }
        }

        public let copy: Int
        public let sections: [Section]

        public init(copy: Int, sections: [Section]) { (self.copy, self.sections) = (copy, sections) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let filer: String
        public let settings: TaxSettings
        public let businesses: [Business]
        /// Schedule E, with up to three houses side by side on each, and the sums of all in the part "T" of the last one.
        public let rentals: [Business]
        /// In the order of the columns. One that nobody entered has no address.
        public let houses: [RentalHouse]
        /// Whose forms count.
        public let year: Int
        /// The houses lost more than they earned, and nobody entered the income that decides how much of it counts.
        public let needsIncome: Bool
        /// What was paid into an IRA or an HSA.
        public let savings: [Savings]
        public let lines: [Line]
        /// Accounts that are marked, but with no line that fits them.
        public let unplaced: [String]
        /// A file for programs that make tax returns. Nil when there is nothing for it.
        public let txf: String?
        /// Lines that the file cannot tell, such as sales of shares.
        public let untold: [String]
        public let complete: Bool

        public init(
            currency: String, filer: String, settings: TaxSettings, businesses: [Business], rentals: [Business] = [], houses: [RentalHouse] = [], needsIncome: Bool = false, savings: [Savings] = [], year: Int, lines: [Line], unplaced: [String], txf: String?, untold: [String], complete: Bool
        ) {
            self.savings = savings
            (self.currency, self.filer, self.lines, self.unplaced, self.settings, self.businesses) = (currency, filer, lines, unplaced, settings, businesses)
            (self.txf, self.untold, self.complete, self.rentals, self.houses, self.year, self.needsIncome) = (txf, untold, complete, rentals, houses, year, needsIncome)
        }
    }
}
