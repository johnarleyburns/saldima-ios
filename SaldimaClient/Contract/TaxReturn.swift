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
    /// The number of the line, as in "304", or empty when only GnuCash knows that it is on the return.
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
        public let isIncome: Bool
        public let place: TaxPlace?

        public init(id: Guid, name: String, path: String, isIncome: Bool, place: TaxPlace?) {
            (self.id, self.name, self.path, self.isIncome, self.place) = (id, name, path, isIncome, place)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let filer: String
        /// Nil when nobody said it.
        public let kind: TaxFilerKind?
        /// All of income and expenses.
        public let accounts: [Account]

        public init(filer: String, kind: TaxFilerKind?, accounts: [Account]) { (self.filer, self.kind, self.accounts) = (filer, kind, accounts) }
    }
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
        public let total: Amount

        public init(id: Guid, name: String, entries: [Entry], total: Amount) { (self.id, self.name, self.entries, self.total) = (id, name, entries, total) }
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
        /// Its name is known. The lines of a business have only numbers here.
        public let isKnown: Bool

        public init(code: String, copy: Int, payers: [Payer], total: Amount, isKnown: Bool) {
            (self.code, self.copy, self.payers, self.total, self.isKnown) = (code, copy, payers, total, isKnown)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let filer: String
        public let lines: [Line]
        /// Accounts that are marked, but with no line that fits them.
        public let unplaced: [String]
        /// A file for programs that make tax returns. Nil when there is nothing for it.
        public let txf: String?
        /// Lines that the file cannot tell, such as sales of shares.
        public let untold: [String]
        public let complete: Bool

        public init(currency: String, filer: String, lines: [Line], unplaced: [String], txf: String?, untold: [String], complete: Bool) {
            (self.currency, self.filer, self.lines, self.unplaced) = (currency, filer, lines, unplaced)
            (self.txf, self.untold, self.complete) = (txf, untold, complete)
        }
    }
}
