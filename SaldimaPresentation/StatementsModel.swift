// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// All statements that were taken in, account by account and month by month: what is
/// left to decide in each, and saving those that come out right.
@MainActor
@Observable
public final class StatementsModel {
    public struct Row: Equatable, Identifiable, Sendable {
        public enum State: Equatable, Sendable {
            /// So many need a category, or a second look.
            case undecided(Int)
            /// One tap records and reconciles it.
            case ready
            /// Something before it is not finished.
            case waits
            /// Everything is recorded, but the file has no closing balance.
            case noBalance
            case reconciled
        }

        public let id: String
        /// "May 2027".
        public let title: String
        public let period: String
        public let closing: String?
        public let state: State
        let account: Guid
        let lines: Set<Guid>
        let through: Day
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let title: String
        public let rows: [Row]
    }

    public private(set) var trouble: LoadTrouble?
    public var problem: String?
    /// What is being saved.
    public private(set) var saving: String?
    public private(set) var outcome: String?
    public private(set) var isKnown = false

    private var statements: [ListStatements.Statement] = []
    private var undoTo: Date?
    private let tools: any ToolCaller
    private let review: ReviewModel
    private let clock: any Clock
    private let when: WhenText
    private let onChange: @MainActor () async -> Void

    public init(
        tools: any ToolCaller, review: ReviewModel, clock: any Clock, when: WhenText,
        onChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.tools = tools
        self.review = review
        self.clock = clock
        self.when = when
        self.onChange = onChange
    }

    public func load() async {
        do {
            let reply = try await tools.call(ListStatements())
            _ = await review.loadAll()
            (statements, undoTo, trouble, isKnown) = (reply.statements, reply.undoTo, nil, true)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: What shows

    public var sections: [Section] {
        Dictionary(grouping: statements, by: \.accountId).map { account, all in
            var isOpen = false
            let rows = all.map { one -> Row in
                let lines = Set(one.lines)
                let left = review.rows(lines).count { $0.choice == .undecided || $0.isDoubtful || $0.isPayment }
                let state: Row.State
                if one.isReconciled {
                    state = .reconciled
                } else {
                    state = left > 0 ? .undecided(left) : one.closing == nil ? (one.waiting > 0 ? .ready : .noBalance) : isOpen ? .waits : .ready
                    // What comes after it opens with its closing balance.
                    if state != .noBalance { isOpen = isOpen || state != .ready }
                }
                return Row(
                    id: one.id, title: title(of: one), period: say("\(when.fullDay(one.from)) to \(when.fullDay(one.through))"),
                    closing: one.closing.map { AmountText.text($0, currency: review.currency(of: account)) }, state: state, account: account, lines: lines, through: one.through)
            }
            return Section(id: account, title: all[0].accountName, rows: rows)
        }.sorted { ($0.title, $0.id.rawValue) < ($1.title, $1.id.rawValue) }
    }

    /// A statement can run from the 15th to the 14th. It is called by the month it ends in.
    private func title(of one: ListStatements.Statement) -> String { when.month(of: one.through) }

    public func row(_ id: String) -> Row? { sections.lazy.flatMap(\.rows).first { $0.id == id } }

    /// What one statement still brings to the book.
    public func open(_ id: String) -> [ReviewRow] { row(id).map { review.rows($0.lines) } ?? [] }

    public var ready: Int { sections.flatMap(\.rows).count { $0.state == .ready } }

    public var total: Int { statements.count }
    public var reconciled: Int { statements.count(where: \.isReconciled) }

    public var undo: String? { undoTo.map { when.moment($0, now: clock.now()) } }

    // MARK: Saving

    /// This one, after those of the account that come before it.
    public func save(_ id: String) async {
        guard let row = row(id), row.state == .ready else { return }
        await saveReady { $0.account == row.account && ($0.through, $0.id) <= (row.through, row.id) }
    }

    /// Every one that comes out right, the oldest first. What does not, and what comes
    /// after it in that account, stays.
    public func saveReady() async { await saveReady { _ in true } }

    private func saveReady(_ isWanted: (Row) -> Bool) async {
        await run {
            var done: Set<String> = [], failed: Set<Guid> = []
            while true {
                let next = sections.flatMap(\.rows)
                    .filter { $0.state == .ready && !failed.contains($0.account) && !done.contains($0.id) && isWanted($0) }
                    .min { ($0.through, $0.id) < ($1.through, $1.id) }
                guard let next else { return done.count }
                if await finish(next) { done.insert(next.id) } else { failed.insert(next.account) }
            }
        }
    }

    private func run(_ work: () async -> Int) async {
        guard saving == nil else { return }
        (saving, problem, outcome) = (say("Saving"), nil, nil)
        do {
            _ = try await tools.call(SetAside(goBack: false))
        } catch {
            (saving, problem) = (nil, say("The book could not be set aside first, so nothing was saved. Is there enough space on this iPhone?"))
            return
        }
        let done = await work()
        saving = nil
        if done > 0 { outcome = done == 1 ? say("1 statement is saved and reconciled.") : say("\(count: done) statements are saved and reconciled.") }
        await onChange()
        await load()
    }

    private func finish(_ row: Row) async -> Bool {
        saving = say("Saving \(row.title)")
        guard await review.settle(row.lines) else {
            await load()
            // Something needs a person after all.
            if let why = review.problem { (problem, review.problem) = ("\(row.title): \(why)", nil) }
            return false
        }
        var isDone = false
        do {
            if statements.first(where: { $0.id == row.id })?.closing != nil { _ = try await tools.call(FinishStatement(id: row.id)) }
            isDone = true
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { "\(row.title): \(message)" } else {
                say("\(row.title) could not be reconciled. Please try again.")
            }
        }
        await load()
        return isDone
    }

    /// Goes back to how the book was before the last time something was saved here.
    public func goBack() async {
        guard saving == nil else { return }
        (saving, problem, outcome) = (say("Going back"), nil, nil)
        defer { saving = nil }
        do {
            _ = try await tools.call(SetAside(goBack: true))
            review.startOver()
            outcome = say("The book is as it was.")
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That did not work. Please try again.") }
        }
        await onChange()
        await load()
    }
}
