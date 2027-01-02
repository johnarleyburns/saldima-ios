// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Looks for entries that no program should have written, and mends them if asked.
public struct CheckBook: ToolCall, Equatable {
    public static let name = "check_book"

    public let repairs: Bool

    public init(repairs: Bool) { self.repairs = repairs }

    /// How many entries have each fault, or had it.
    public struct Reply: Codable, Equatable, Sendable {
        public let unbalanced: Int
        /// Without an account, or with one that is not in the book.
        public let lost: Int
        /// With two amounts where there can be only one.
        public let uneven: Int
        public let idle: Int
        public let empty: Int

        public init(unbalanced: Int, lost: Int, uneven: Int, empty: Int, idle: Int = 0) { (self.unbalanced, self.lost, self.uneven, self.empty, self.idle) = (unbalanced, lost, uneven, empty, idle) }
    }
}
