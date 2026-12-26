// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Statements that were taken in, one by one. Only the book on the phone answers these.

public struct ListStatements: ToolCall, Equatable {
    public static let name = "list_statements"

    public init() {}

    public struct Statement: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let accountId: Guid
        public let accountName: String
        public let name: String
        public let from: Day
        public let through: Day
        public let opening: Amount?
        public let closing: Amount?
        /// Its lines, as they are called in the list of bank transactions.
        public let lines: [Guid]
        /// Those that nobody has decided about.
        public let waiting: Int
        public let isReconciled: Bool

        public init(
            id: String, accountId: Guid, accountName: String, name: String, from: Day, through: Day, opening: Amount?,
            closing: Amount?, lines: [Guid], waiting: Int, isReconciled: Bool
        ) {
            self.id = id
            self.accountId = accountId
            self.accountName = accountName
            self.name = name
            self.from = from
            self.through = through
            self.opening = opening
            self.closing = closing
            self.lines = lines
            self.waiting = waiting
            self.isReconciled = isReconciled
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// The oldest first.
        public let statements: [Statement]
        /// When the book was set aside, if it can go back to that.
        public let undoTo: Date?

        public init(statements: [Statement], undoTo: Date?) {
            self.statements = statements
            self.undoTo = undoTo
        }
    }
}

/// Reconciles the account with one statement whose lines are all in the book. It
/// refuses unless that comes to the closing balance, to the cent.
public struct FinishStatement: ToolCall, Equatable {
    public static let name = "finish_statement"

    public let id: String

    public init(id: String) { self.id = id }

    public struct Reply: Codable, Equatable, Sendable {
        public let reconciled: Int

        public init(reconciled: Int) { self.reconciled = reconciled }
    }
}

/// Sets the book aside before many changes, or goes back to that.
public struct SetAside: ToolCall, Equatable {
    public static let name = "set_aside"

    public let goBack: Bool

    public init(goBack: Bool) { self.goBack = goBack }

    public struct Reply: Codable, Equatable, Sendable {
        public init() {}
    }
}
