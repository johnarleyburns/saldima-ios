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
