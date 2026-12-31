// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Settings that change how the entries of a book are kept.
public struct GetBookRules: ToolCall, Equatable {
    public static let name = "get_book_rules"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        /// Entries from longer ago than so many days are only to be read. 0 is never.
        public let lockDays: Int
        /// The number belongs to the side in the bank account and not to the whole entry.
        public let numbersSides: Bool

        public init(lockDays: Int, numbersSides: Bool) { (self.lockDays, self.numbersSides) = (lockDays, numbersSides) }
    }
}

public struct SetBookRules: ToolCall, Equatable {
    public static let name = "set_book_rules"

    public let lockDays: Int
    public let numbersSides: Bool

    public init(lockDays: Int, numbersSides: Bool) { (self.lockDays, self.numbersSides) = (lockDays, numbersSides) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
