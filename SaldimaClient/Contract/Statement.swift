// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A balance sheet or an income statement, account by account. The closed service
/// never had this. Only the book on the phone answers it.
public struct GetStatement: ToolCall, Equatable {
    public static let name = "get_statement"

    /// The first day of an income statement. A balance sheet has none.
    public let from: Day?
    /// The last day that counts.
    public let to: Day

    public init(from: Day? = nil, to: Day) {
        self.from = from
        self.to = to
    }

    public enum Group: String, Codable, Equatable, Sendable {
        case assets, liabilities, equity, income, expenses
    }

    /// Amounts read the natural way round: a debt, a sale and capital are positive.
    public struct Line: Codable, Equatable, Sendable, Identifiable {
        public let id: Guid
        /// The account above it in the same group.
        public let parentId: Guid?
        public let name: String
        public let placeholder: Bool
        /// Its own, without what is below it.
        public let balance: Amount
        /// With everything below it.
        public let total: Amount

        public init(id: Guid, parentId: Guid?, name: String, placeholder: Bool, balance: Amount, total: Amount) {
            self.id = id
            self.parentId = parentId
            self.name = name
            self.placeholder = placeholder
            self.balance = balance
            self.total = total
        }
    }

    public struct Section: Codable, Equatable, Sendable {
        public let group: Group
        /// Parents before their children, and none without an amount somewhere.
        public let lines: [Line]
        /// For equity, with the earnings that no closing entry has moved there yet.
        public let total: Amount

        public init(group: Group, lines: [Line], total: Amount) {
            self.group = group
            self.lines = lines
            self.total = total
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let sections: [Section]
        /// Income less expenses up to that day, which belongs to the owners too. Nil
        /// in an income statement.
        public let earnings: Amount?
        /// What other currencies and shares are worth more than they were booked for. Nil without any.
        public let gains: Amount?
        /// Net worth, or net profit.
        public let net: Amount
        /// Liabilities and equity together: the same as the assets when the book is
        /// complete. Nil in an income statement.
        public let otherSide: Amount?
        /// False when something in another currency could not be counted.
        public let complete: Bool

        public init(
            currency: String, sections: [Section], earnings: Amount? = nil, gains: Amount? = nil, net: Amount, otherSide: Amount? = nil,
            complete: Bool
        ) {
            self.currency = currency
            self.sections = sections
            self.earnings = earnings
            self.gains = gains
            self.net = net
            self.otherSide = otherSide
            self.complete = complete
        }
    }
}
