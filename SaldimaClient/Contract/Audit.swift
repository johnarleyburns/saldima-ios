// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Looks through the whole book for what adds up and still looks wrong. It changes nothing.
public struct AuditBook: ToolCall, Equatable {
    public static let name = "audit_book"

    public init() {}

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case unplaced, belowZero = "below_zero", twice, missing, misplaced, personal, unusual, future, leftOver = "left_over", notReconciled = "not_reconciled"
        /// An invoice or a bill that should have been paid a month ago.
        case overdue
    }

    public struct Finding: Codable, Equatable, Hashable, Identifiable, Sendable {
        /// Stays the same as long as it is about the same thing.
        public let id: String
        public let kind: Kind
        public let transactionId: Guid?
        public let splitId: Guid?
        public let accountId: Guid?
        /// Where the side belongs, going by the other entries.
        public let betterId: Guid?
        /// The entry that is the same.
        public let otherId: Guid?
        public let day: Day?
        public let words: String
        public let amount: Amount?
        public let usual: Amount?
        public let currency: String
        /// Somebody looked at it and it is right.
        public var isFine: Bool
        /// How many entries it is about.
        public let count: Int

        public init(
            id: String, kind: Kind, transactionId: Guid? = nil, splitId: Guid? = nil, accountId: Guid? = nil, betterId: Guid? = nil, otherId: Guid? = nil,
            day: Day? = nil, words: String, amount: Amount? = nil, usual: Amount? = nil, currency: String, isFine: Bool = false, count: Int = 1
        ) {
            (self.id, self.kind, self.transactionId, self.splitId, self.accountId) = (id, kind, transactionId, splitId, accountId)
            (self.betterId, self.otherId, self.day, self.words, self.amount) = (betterId, otherId, day, words, amount)
            self.count = count
            (self.usual, self.currency, self.isFine) = (usual, currency, isFine)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// The most important first, and then the newest.
        public let findings: [Finding]

        public init(findings: [Finding]) { self.findings = findings }
    }
}

/// Remembers that something the audit found is right as it is, or that it is not.
public struct SetFine: ToolCall, Equatable {
    public static let name = "set_fine"

    public let findingId: String
    public let isFine: Bool

    public init(findingId: String, isFine: Bool) { (self.findingId, self.isFine) = (findingId, isFine) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Puts sides of entries into other accounts. Either all of them, or none.
public struct MoveSides: ToolCall, Equatable {
    public static let name = "move_sides"

    public struct Move: Codable, Equatable, Hashable, Sendable {
        public let transactionId: Guid
        public let splitId: Guid
        public let accountId: Guid

        public init(transactionId: Guid, splitId: Guid, accountId: Guid) { (self.transactionId, self.splitId, self.accountId) = (transactionId, splitId, accountId) }
    }

    public let moves: [Move]

    public init(moves: [Move]) { self.moves = moves }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
