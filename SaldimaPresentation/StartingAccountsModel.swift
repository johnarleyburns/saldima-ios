// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// More starting accounts for a book that has some, as GnuCash's "New Account Hierarchy".
@MainActor
@Observable
public final class StartingAccountsModel: Identifiable {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: [String]
        public let name: String
        /// "Expenses, Office"
        public let place: String
        public let isChosen: Bool
    }

    public var template: BookTemplate = BookTemplates.smallBusiness {
        didSet { if template != oldValue { known = nil } }
    }
    public private(set) var problem: String?
    public private(set) var isWorking = false
    public private(set) var isDone = false

    private var known: [StartingAccount]?
    private var chosen: Set<[String]> = []
    private let book: LocalBook?
    private let onDone: @MainActor () async -> Void

    public init(tools: any ToolCaller, onDone: @escaping @MainActor () async -> Void = {}) {
        book = tools as? LocalBook
        self.onDone = onDone
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public func load() async {
        let template = template
        guard let found = try? await book?.startingAccounts(of: template), template == self.template else { return }
        known = found
        chosen = Set(found.filter { !$0.isThere }.map(\.path))
    }

    public var isKnown: Bool { known != nil }

    /// Only what is not in the book yet.
    public var rows: [Row] {
        (known ?? []).filter { !$0.isThere }.map { account in
            Row(
                id: account.path, name: account.path.last ?? "", place: account.path.dropLast().joined(separator: ", "), isChosen: isChosen(account.path))
        }
    }

    /// Something in a group needs the group.
    private func isChosen(_ path: [String]) -> Bool { chosen.contains { $0.starts(with: path) } }

    /// A group goes with everything in it.
    public func turn(_ path: [String]) {
        let inside = Set(rows.map(\.id).filter { $0.starts(with: path) })
        if isChosen(path) { chosen.subtract(inside) } else { chosen.formUnion(inside) }
    }

    public var canSave: Bool { !isWorking && rows.contains(where: \.isChosen) }

    public func save() async {
        guard canSave, let book else { return }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            _ = try await book.addStartingAccounts(of: template, chosen)
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return
        }
        isDone = true
        await onDone()
    }
}

extension LocalBook {
    func startingAccounts(of template: BookTemplate) async throws -> [StartingAccount] {
        try await opened().store.startingAccounts(of: template)
    }

    func addStartingAccounts(of template: BookTemplate, _ chosen: Set<[String]>) async throws -> Int {
        let store = try opened().store, ids = ids
        return try await saving { try await store.addStartingAccounts(of: template, chosen, ids: ids) }
    }
}
