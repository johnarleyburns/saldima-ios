// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Every book in the account.
public struct ListBooks: ToolCall, Equatable {
    public static let name = "list_books"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let books: [BookSummary]

        public init(books: [BookSummary]) {
            self.books = books
        }
    }
}

public struct BookSummary: Codable, Equatable, Identifiable, Sendable {
    public let bookId: String
    public let name: String
    public let templateId: String
    public let template: String
    public let currency: String
    public let createdAt: Instant
    /// True for the one this sign-in works in now.
    public let active: Bool

    public init(
        bookId: String, name: String, templateId: String, template: String,
        currency: String, createdAt: Instant, active: Bool
    ) {
        self.bookId = bookId
        self.name = name
        self.templateId = templateId
        self.template = template
        self.currency = currency
        self.createdAt = createdAt
        self.active = active
    }

    public var id: String { bookId }
}

/// Every later call works in this book. Other devices and assistants keep theirs.
public struct SwitchBook: ToolCall, Equatable {
    public static let name = "switch_book"

    public let bookId: String

    public init(bookId: String) {
        self.bookId = bookId
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let bookId: String
        public let name: String
        public let templateId: String
        public let template: String
        public let currency: String

        public init(bookId: String, name: String, templateId: String, template: String, currency: String) {
            self.bookId = bookId
            self.name = name
            self.templateId = templateId
            self.template = template
            self.currency = currency
        }
    }
}

/// The accounts a new book starts with.
public enum BookTemplate: String, CaseIterable, Codable, Identifiable, Sendable {
    case personal
    case smallBusiness = "small-business"
    case insuranceAgency = "insurance-agency"
    case propertyRental = "property-rental"
    case shortTermRental = "airbnb-host"
    case dropshipper
    case taxPreparer = "tax-preparer"
    case freelancer
    case restaurant
    case contractor
    case retailStorefront = "retail-storefront"
    case professionalServices = "professional-services"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .personal: "Personal"
        case .smallBusiness: "Small business"
        case .insuranceAgency: "Insurance agency"
        case .propertyRental: "Property rental"
        case .shortTermRental: "Short-term rental"
        case .dropshipper: "Drop shipper or online reseller"
        case .taxPreparer: "Tax preparer"
        case .freelancer: "Freelancer or consultant"
        case .restaurant: "Restaurant"
        case .contractor: "Construction contractor"
        case .retailStorefront: "Retail storefront"
        case .professionalServices: "Professional services"
        }
    }
}

/// Adds a book. The open one stays open: `SwitchBook` goes to the new one.
public struct CreateBook: ToolCall, Equatable {
    public static let name = "create_book"

    public let name: String
    public let template: BookTemplate
    public let currency: String
    /// Checks the inputs and makes nothing.
    public let dryRun: Bool?

    public init(name: String, template: BookTemplate, currency: String, dryRun: Bool? = nil) {
        self.name = name
        self.template = template
        self.currency = currency
        self.dryRun = dryRun
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let bookId: String
        public let name: String
        public let templateId: String
        public let template: String
        public let currency: String
        public let createdAt: Instant
        public let dryRun: Bool

        public init(
            bookId: String, name: String, templateId: String, template: String,
            currency: String, createdAt: Instant, dryRun: Bool = false
        ) {
            self.bookId = bookId
            self.name = name
            self.templateId = templateId
            self.template = template
            self.currency = currency
            self.createdAt = createdAt
            self.dryRun = dryRun
        }
    }
}
