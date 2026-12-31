// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Settings that belong to the book and not to the phone.
@MainActor
@Observable
public final class BookRulesModel {
    /// When the lock is turned on.
    public static let usualDays = 90

    public private(set) var isKnown = false
    public private(set) var trouble: LoadTrouble?
    public private(set) var lockDays = 0
    public private(set) var numbersSides = false
    public private(set) var isWorking = false
    public private(set) var problem: String?
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    init(tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) { (self.tools, self.changed) = (tools, changed) }

    public func load() async {
        do {
            let reply = try await tools.call(GetBookRules())
            (lockDays, numbersSides, isKnown, trouble) = (reply.lockDays, reply.numbersSides, true, nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    public var isLocking: Bool { lockDays > 0 }

    public func setLockDays(_ days: Int) async { await save(days: min(max(days, 0), 3650), sides: numbersSides) }
    public func setNumbersSides(_ isOn: Bool) async { await save(days: lockDays, sides: isOn) }

    private func save(days: Int, sides: Bool) async {
        guard !isWorking, days != lockDays || sides != numbersSides else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await tools.call(SetBookRules(lockDays: days, numbersSides: sides))
            (lockDays, numbersSides, problem) = (days, sides, nil)
            await changed()
        } catch {
            problem = say("That was not saved. Please try again.")
        }
    }
}

extension LocalBook {
    func bookRules() async throws -> GetBookRules.Reply {
        let rules = try await opened().store.rules()
        return .init(lockDays: rules.lockDays, numbersSides: rules.numbersSides)
    }

    func setBookRules(_ call: SetBookRules) async throws -> SetBookRules.Reply {
        let store = try opened().store
        try await saving { try await store.setRules(.init(lockDays: max(0, call.lockDays), numbersSides: call.numbersSides)) }
        return .init()
    }

    /// The book may say that what is long ago stays as it is.
    func isLong(ago day: String, in store: BookStore) async throws -> Bool {
        guard let first = try await store.rules().firstOpenDay(on: when.dayOf(clock.now()).rawValue) else { return false }
        return day.prefix(10) < first
    }

    func checkIsOpen(_ day: String, in store: BookStore) async throws {
        guard try await isLong(ago: day, in: store) else { return }
        let days = try await store.rules().lockDays
        throw Self.invalid(say("This book locks entries that are older than \(count: days) days. You can change that under Book options."))
    }
}
