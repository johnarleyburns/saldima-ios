// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Checks a book, says what is wrong, and mends it when that is wanted.
@MainActor
@Observable
public final class BookCheckModel {
    public private(set) var isWorking = false
    /// What was found and can be mended.
    public private(set) var found: [String] = []
    /// What came of it.
    public private(set) var notice: String?
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    init(tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) { (self.tools, self.changed) = (tools, changed) }

    public func check() async {
        guard let reply = await ask(repairs: false) else { return }
        found = [
            (reply.unbalanced, say("Do not add up")), (reply.lost, say("Without a known account")), (reply.uneven, say("Two amounts in one currency")), (reply.empty, say("Empty")),
        ].filter { $0.0 > 0 }.map { "\($0.1): \($0.0)" }
        if found.isEmpty { notice = say("Everything in this book adds up.") }
    }

    public func repair() async {
        found = []
        guard await ask(repairs: true) != nil else { return }
        notice = say("The book is repaired.")
        await changed()
    }

    public func leave() { found = [] }

    private func ask(repairs: Bool) async -> CheckBook.Reply? {
        guard !isWorking else { return nil }
        (isWorking, notice) = (true, nil)
        defer { isWorking = false }
        do {
            return try await tools.call(CheckBook(repairs: repairs))
        } catch {
            notice = if case .refused(let message) = LoadTrouble(error) { message } else { say("The book could not be read. Please try again.") }
            return nil
        }
    }
}
