// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaClient
import SaldimaCore

/// All shares and funds that the book lists.
@MainActor
@Observable
public final class SecuritiesModel {
    /// One that is being typed.
    public struct Draft: Equatable, Identifiable, Sendable {
        /// Nil for a new one.
        public let old: SecurityCard?
        public var security: ListSecurities.Security
        public let id: String

        /// Not while an account is kept in it.
        public var canBeRemoved: Bool { old != nil && security.accounts == 0 }
        public var isComplete: Bool { ![security.card.name, security.card.code].contains { $0.allSatisfy(\.isWhitespace) } }
    }

    public private(set) var securities: [ListSecurities.Security]?
    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    public init(tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) { (self.tools, self.changed) = (tools, changed) }

    public func load() async {
        do {
            (securities, trouble) = (try await tools.call(ListSecurities()).securities, nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    /// "ACME, NASDAQ"
    public func about(_ security: ListSecurities.Security) -> String { security.card.code + ", " + security.card.market }

    /// How finely one can be cut: whole ones, tenths and so on, and whatever the book has.
    public static func parts(with current: Int64) -> [Int64] {
        let usual: [Int64] = [1, 10, 100, 1000, 10_000, 100_000, 1_000_000, 10_000_000, 100_000_000, 1_000_000_000]
        return usual.contains(current) ? usual : (usual + [current]).sorted()
    }

    public func new() -> Draft { Draft(old: nil, security: .init(card: .init()), id: "") }
    public func draft(of security: ListSecurities.Security) -> Draft { Draft(old: security.card, security: security, id: security.id) }

    public func save(_ draft: Draft) async -> Bool {
        guard draft.isComplete else { return false }
        return await run { _ = try await $0.call(SaveSecurity(draft.security, old: draft.old)) }
    }

    public func remove(_ draft: Draft) async -> Bool {
        guard let old = draft.old, draft.canBeRemoved else { return false }
        return await run { _ = try await $0.call(RemoveSecurity(old)) }
    }

    private func run(_ work: (any ToolCaller) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await work(tools)
            problem = nil
            await load()
            await changed()
            return true
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return false
        }
    }
}
