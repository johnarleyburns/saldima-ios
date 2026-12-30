// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Everything that can be chosen for a report that lists transactions.
public struct LedgerChoices: Codable, Equatable, Sendable {
    /// What lines are put in order by, and together by.
    public enum Key: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, account, accountCode, date, reconciledDay, state, register, otherAccount, otherAccountCode
        case amount, description, number, memo, notes

        public var id: Self { self }
        public var isDate: Bool { self == .date || self == .reconciledDay }
        public var makesGroups: Bool { ![.none, .register, .amount].contains(self) }
    }

    public enum Period: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, day, week, month, quarter, year
        public var id: Self { self }
    }

    public struct Sort: Codable, Equatable, Sendable {
        public var key: Key
        public var isDescending = false
        /// For a day: what is added up together.
        public var period: Period
        /// For anything else.
        public var hasSubtotals: Bool

        public init(_ key: Key, period: Period = .month, hasSubtotals: Bool = true) {
            (self.key, self.period, self.hasSubtotals) = (key, period, hasSubtotals)
        }

        public var makesGroups: Bool { key.isDate ? period != .none : hasSubtotals && key.makesGroups }
    }

    /// Whose day it is that the report's days are about.
    public enum DayKind: String, Codable, CaseIterable, Identifiable, Sendable {
        case posted, reconciled, entered
        public var id: Self { self }
    }

    public enum Which: String, Codable, CaseIterable, Identifiable, Sendable {
        case without, only, with
        public var id: Self { self }
    }

    public enum Signs: String, Codable, CaseIterable, Identifiable, Sendable {
        case creditAccounts, incomeAndExpenses, asInTheBook
        public var id: Self { self }
    }

    public enum State: String, Codable, CaseIterable, Identifiable, Sendable {
        case open = "n", cleared = "c", reconciled = "y"
        public var id: Self { self }
    }

    public struct Search: Codable, Equatable, Sendable {
        public var text = ""
        public var isRegularExpression = false
        public var excludes = false
        public var ignoresCase = true

        public init() {}
    }

    /// In the order in which they stand beside each other.
    public enum Column: String, Codable, CaseIterable, Identifiable, Sendable {
        case day, entered, reconciled, number, description, invoice, memo, notes, account, accountCode, otherAccount, otherAccountCode, shares, price, balance, running
        public var id: Self { self }
    }

    /// Whose form a tax statement has.
    public enum TaxForm: String, Codable, CaseIterable, Identifiable, Sendable {
        case plain, australia, unitedKingdom
        public var id: Self { self }
    }

    /// More columns of a tax statement.
    public enum TaxDetail: String, Codable, CaseIterable, Identifiable, Sendable {
        case eachSale, eachPurchase, eachTax, grossBalance, netBalance, payable
        public var id: Self { self }
    }

    /// Nil for those that the report takes by itself.
    public var accounts: Set<Guid>?
    public var first = Sort(.account)
    public var second = Sort(.register, hasSubtotals: false)
    public var day = DayKind.posted
    public var signs = Signs.creditAccounts
    /// Only with, and only without, one of these on the other side.
    public var with: Set<Guid>?
    public var without: Set<Guid>?
    public var accountSearch = Search()
    public var search = Search()
    public var state: State?
    public var voids = Which.without
    public var closing = Which.without
    public var hasOtherSides = false
    public var columns: Set<Column> = [.day, .number, .description, .memo, .notes, .otherAccount]
    public var hasDebitAndCredit = true
    public var hasFullNames = false
    public var hasCodes = false
    /// What is written about an account, below its name.
    public var hasDescriptions = false
    /// Each account in its own currency or in shares, and a total for each of these, instead of all in one.
    public var keepsUnits = false
    public var hasGrandTotal = true
    public var hasOnlyTotals = false
    /// The totals beside each other, before the lines.
    public var hasSummary = false
    /// Of a tax statement. Nil for all income, for all expenses, and for the accounts of the book's sales taxes.
    public var sales: Set<Guid>?
    public var purchases: Set<Guid>?
    public var taxes: Set<Guid>?
    public var taxForm = TaxForm.plain
    public var taxDetails: Set<TaxDetail> = []
    /// Where the worth of other currencies and shares comes from.
    public var prices = ReportChoices.Prices.nearest

    public init() {}

    /// As GnuCash starts each of them.
    public static func usual(for report: ReportName) -> LedgerChoices {
        var choices = LedgerChoices()
        switch report {
        case .generalLedger:
            choices.first = Sort(.accountCode)
            choices.columns = [.day, .description, .balance]
            (choices.hasGrandTotal, choices.hasCodes) = (false, true)
        case .reconciliationReport:
            (choices.first, choices.second, choices.day) = (Sort(.state), Sort(.date, period: .none), .reconciled)
            choices.columns = [.day, .reconciled, .number, .description, .otherAccount]
        case .generalJournal:
            (choices.first, choices.second) = (Sort(.none), Sort(.register, hasSubtotals: false))
            choices.columns = [.day, .description, .memo, .notes, .account]
        case .taxStatement:
            (choices.first, choices.second) = (Sort(.date, period: .none), Sort(.none))
            choices.columns = [.day, .number, .description, .memo, .notes]
        case .register:
            choices.first = Sort(.none)
            (choices.voids, choices.closing) = (.with, .with)
            choices.columns = [.day, .number, .description, .memo, .otherAccount, .balance]
        default: break
        }
        return choices
    }
}

public struct RunLedger: ToolCall, Equatable {
    public static let name = "run_ledger"

    public let report: ReportName
    public let from: Day
    public let to: Day
    public let choices: LedgerChoices

    public init(_ report: ReportName, from: Day, to: Day, choices: LedgerChoices) {
        (self.report, self.from, self.to, self.choices) = (report, from, to, choices)
    }

    public enum Group: Codable, Hashable, Sendable {
        case account(Guid)
        /// Several other sides.
        case split
        case period(LedgerChoices.Period, from: Day, to: Day)
        /// Nil for voided.
        case state(LedgerChoices.State?)
        case text(String)
    }

    public struct Line: Codable, Equatable, Sendable {
        public enum Kind: Codable, Equatable, Sendable {
            case heading(Int, Group), entry, otherSide, total(Int, Group), grandTotal
        }

        public let kind: Kind
        public var transaction: Guid?
        public var day: Day?, entered: Day?, reconciled: Day?
        public var number = "", description = "", memo = "", notes = ""
        public var isVoided = false
        public var account: Guid?
        /// Nil for several, or when it is not a line of its own.
        public var otherAccount: Guid?
        public var hasSeveralOthers = false
        /// As in the book, for debit and credit.
        public var amount: Amount?
        /// The way it reads.
        public var shown: Amount?
        public var moneyIn: Amount?, moneyOut: Amount?
        public var balance: Amount?
        public var runningGroup: Amount?, runningGrand: Amount?
        /// One for each column of a tax statement.
        public var columns: [Amount?] = []
        /// In the account's own unit, where that is not the report's. Without an amount, all of the line is in that unit.
        public var own: Amount?, unit: String?
        /// How many shares, or how much of another currency, and what one was entered for: "131.0625" of "USD".
        public var count: String?, price: String?, priceCurrency: String?

        public init(_ kind: Kind) { self.kind = kind }
    }

    public enum TaxColumn: Codable, Hashable, Sendable {
        case grossSales, netSales, salesTax, grossPurchases, netPurchases, purchaseTax, grossBalance, netBalance, payable
        case account(Guid)
        /// Of a form.
        case box(String)
    }

    public struct Summary: Codable, Equatable, Sendable {
        public struct Row: Codable, Equatable, Sendable {
            /// Nil for the last, of all of them.
            public let group: Group?
            public let amounts: [Amount?]
            public let total: Amount
            public let average: Amount?

            public init(group: Group?, amounts: [Amount?], total: Amount, average: Amount?) {
                (self.group, self.amounts, self.total, self.average) = (group, amounts, total, average)
            }
        }

        public let columns: [Group]
        public let rows: [Row]
        /// Nil for the currency of the report.
        public let unit: String?

        public init(columns: [Group], rows: [Row], unit: String? = nil) { (self.columns, self.rows, self.unit) = (columns, rows, unit) }
    }

    public struct AccountName: Codable, Equatable, Sendable {
        public let name: String, path: String, code: String, description: String

        public init(name: String, path: String, code: String, description: String = "") { (self.name, self.path, self.code, self.description) = (name, path, code, description) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let lines: [Line]
        /// One for each unit.
        public let summaries: [Summary]
        /// The number of the invoice that an entry is of.
        public var invoices: [Guid: String] = [:]
        public let columns: [TaxColumn]
        public let accounts: [Guid: AccountName]
        public let complete: Bool
        /// The prices of other currencies or shares matter here.
        public let hasPrices: Bool

        public init(
            currency: String, lines: [Line], summaries: [Summary], columns: [TaxColumn] = [], accounts: [Guid: AccountName], complete: Bool, hasPrices: Bool = false
        ) {
            self.hasPrices = hasPrices
            (self.currency, self.lines, self.summaries, self.accounts, self.complete) = (currency, lines, summaries, accounts, complete)
            self.columns = columns
        }
    }
}
