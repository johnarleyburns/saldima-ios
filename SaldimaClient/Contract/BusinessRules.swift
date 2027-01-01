// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What new invoices and bills start with: the usual sales tax, how dates are written, and how numbers go on. The book keeps it, as GnuCash does.
public struct BusinessRulesCard: Codable, Equatable, Hashable, Sendable {
    public enum Count: String, Codable, CaseIterable, Identifiable, Sendable {
        case invoice, bill, voucher, customer, vendor, employee, job
        public var id: Self { self }
    }

    /// "INV-" and four digits.
    public struct Counter: Codable, Equatable, Hashable, Identifiable, Sendable {
        public let id: Count
        /// What the next one gets.
        public var next: Int64
        public var before: String
        public var digits: Int
        public var after: String

        public init(id: Count, next: Int64, before: String, digits: Int, after: String) { (self.id, self.next, self.before, self.digits, self.after) = (id, next, before, digits, after) }
    }

    /// For customers and vendors without one of their own.
    public var customerTaxId: Guid?
    public var vendorTaxId: Guid?
    public var dates: CheckChoices.DateStyle
    /// "%d %B %Y", for a style of one's own.
    public var pattern: String
    public var counters: [Counter]

    public init(customerTaxId: Guid? = nil, vendorTaxId: Guid? = nil, dates: CheckChoices.DateStyle = .local, pattern: String = "%d %B %Y", counters: [Counter] = []) {
        (self.customerTaxId, self.vendorTaxId, self.dates, self.pattern, self.counters) = (customerTaxId, vendorTaxId, dates, pattern, counters)
    }
}

public struct SaveBusinessRules: ToolCall, Equatable {
    public static let name = "save_business_rules"

    public let rules: BusinessRulesCard

    public init(_ rules: BusinessRulesCard) { self.rules = rules }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
