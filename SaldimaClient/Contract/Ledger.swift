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
        public var makesGroups: Bool { ![.none, .register, .amount, .number].contains(self) }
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
        case day, entered, reconciled, number, description, memo, notes, account, otherAccount, balance, running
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
    public var hasGrandTotal = true
    public var hasOnlyTotals = false
    /// The totals beside each other, before the lines.
    public var hasSummary = false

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

        public init(_ kind: Kind) { self.kind = kind }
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

        public init(columns: [Group], rows: [Row]) { (self.columns, self.rows) = (columns, rows) }
    }

    public struct AccountName: Codable, Equatable, Sendable {
        public let name: String, path: String, code: String

        public init(name: String, path: String, code: String) { (self.name, self.path, self.code) = (name, path, code) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let lines: [Line]
        public let summary: Summary?
        public let accounts: [Guid: AccountName]
        public let complete: Bool

        public init(currency: String, lines: [Line], summary: Summary?, accounts: [Guid: AccountName], complete: Bool) {
            (self.currency, self.lines, self.summary, self.accounts, self.complete) = (currency, lines, summary, accounts, complete)
        }
    }
}
