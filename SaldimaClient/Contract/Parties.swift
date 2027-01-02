// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Everything between the business and one customer, vendor or employee, or about one job.
public struct RunParty: ToolCall, Equatable {
    public static let name = "run_party"

    public let party: Guid
    public let isJob: Bool
    public let from: Day
    public let to: Day
    /// How old something is counts from its own day, instead of the day it is due.
    public let isAgedByPosting: Bool

    public init(_ party: Guid, isJob: Bool, from: Day, to: Day, isAgedByPosting: Bool = false) {
        (self.party, self.isJob, self.from, self.to, self.isAgedByPosting) = (party, isJob, from, to, isAgedByPosting)
    }

    public struct Line: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case document, creditNote, payment }

        public let kind: Kind
        public let day: Day
        public let due: Day?
        public let number: String
        public let text: String
        public let net: Amount?
        public let tax: Amount?
        /// A payment is negative.
        public let amount: Amount
        public let balance: Amount
        /// The numbers of what a payment was for.
        public let paid: [String]
        /// How much each of them got, in the same order.
        public let paidAmounts: [Amount]
        public let isSettled: Bool

        public init(
            kind: Kind, day: Day, due: Day?, number: String, text: String, net: Amount?, tax: Amount?, amount: Amount, balance: Amount, paid: [String], paidAmounts: [Amount], isSettled: Bool
        ) {
            (self.kind, self.day, self.due, self.number, self.text, self.net, self.tax) = (kind, day, due, number, text, net, tax)
            self.paidAmounts = paidAmounts
            (self.amount, self.balance, self.paid, self.isSettled) = (amount, balance, paid, isSettled)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let before: Amount
        public let lines: [Line]
        public let net: Amount, tax: Amount
        public let raised: Amount, lowered: Amount
        public let balance: Amount
        /// Paid ahead, not due yet, and late by up to 30, 60 and 90 days and more. Six in all.
        public let ages: [Amount]

        public init(currency: String, before: Amount, lines: [Line], net: Amount, tax: Amount, raised: Amount, lowered: Amount, balance: Amount, ages: [Amount]) {
            (self.currency, self.before, self.lines, self.net, self.tax) = (currency, before, lines, net, tax)
            (self.raised, self.lowered, self.balance, self.ages) = (raised, lowered, balance, ages)
        }
    }
}

public struct CustomerChoices: Codable, Equatable, Sendable {
    public enum Order: String, Codable, CaseIterable, Identifiable, Sendable {
        case name, profit, markup, sales, costs
        public var id: Self { self }
    }

    public var order = Order.name
    public var isDescending = false
    public var showsInactive = false
    public var showsUnused = false
    public var showsCosts = true
    /// Nil for all accounts of the kind.
    public var incomes: Set<Guid>?
    public var expenses: Set<Guid>?

    public init() {}
}

public struct AgingChoices: Codable, Equatable, Sendable {
    public enum Order: String, Codable, CaseIterable, Identifiable, Sendable {
        case name, total, oldest
        public var id: Self { self }
    }

    public var order = Order.name
    public var isDescending = false
    /// Also those who owe nothing any more.
    public var showsSettled = false
    /// How old something is counts from its own day, instead of the day it is due.
    public var isAgedByPosting = false
    public var showsAddress = false
    /// Also those who are no longer active, as desktop GnuCash has it since 5.18.
    public var showsInactive = false

    public init() {}
}

/// Who owes, or whom is owed, at the end of a day.
public struct RunAging: ToolCall, Equatable {
    public static let name = "run_aging"

    public let isReceivable: Bool
    public let day: Day
    public let choices: AgingChoices

    public init(isReceivable: Bool, day: Day, choices: AgingChoices = .init()) { (self.isReceivable, self.day, self.choices) = (isReceivable, day, choices) }

    public struct Row: Codable, Equatable, Sendable {
        public let partner: Guid
        public let name: String
        /// Address, phone and e-mail, in lines.
        public let address: [String]
        /// Paid ahead, not due, up to 30, 60 and 90 days late, more, and all of it.
        public let amounts: [Amount]

        public init(partner: Guid, name: String, address: [String], amounts: [Amount]) { (self.partner, self.name, self.address, self.amounts) = (partner, name, address, amounts) }
    }

    /// All who are billed in one currency.
    public struct Group: Codable, Equatable, Sendable {
        public let currency: String
        public let rows: [Row]
        public let total: [Amount]

        public init(currency: String, rows: [Row], total: [Amount]) { (self.currency, self.rows, self.total) = (currency, rows, total) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// The book's own currency comes first.
        public let groups: [Group]
        /// How many with something open were left out, because they are no longer active.
        public let leftOut: Int

        public init(groups: [Group], leftOut: Int = 0) { (self.groups, self.leftOut) = (groups, leftOut) }
    }
}

/// What each customer brought in.
public struct RunCustomers: ToolCall, Equatable {
    public static let name = "run_customers"

    public let from: Day
    public let to: Day
    public let choices: CustomerChoices

    public init(from: Day, to: Day, choices: CustomerChoices = .init()) { (self.from, self.to, self.choices) = (from, to, choices) }

    public struct Row: Codable, Equatable, Sendable {
        /// Nil for what has no customer.
        public let customer: Guid?
        public let name: String
        public let sales: Amount, costs: Amount, profit: Amount
        /// Percent of the sales. Nil without any.
        public let markup: Int?

        public init(customer: Guid?, name: String, sales: Amount, costs: Amount, profit: Amount, markup: Int?) {
            (self.customer, self.name, self.sales, self.costs, self.profit, self.markup) = (customer, name, sales, costs, profit, markup)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let rows: [Row]
        public let total: Row
        public let complete: Bool

        public init(currency: String, rows: [Row], total: Row, complete: Bool) {
            (self.currency, self.rows, self.total, self.complete) = (currency, rows, total, complete)
        }
    }
}
