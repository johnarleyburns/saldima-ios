// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Closes the books at the end of a year, for those who do that.
@MainActor
@Observable
public final class YearClosingModel {
    public enum Side: Identifiable, Sendable {
        case income, expenses

        public var id: Self { self }
    }

    public struct Line: Equatable, Identifiable, Sendable {
        public let title: String
        public let amount: String
        public var id: String { title + amount }
    }

    public struct Past: Equatable, Identifiable, Sendable {
        public let id: Day
        public let day: String
        public let words: String
    }

    public var pickedDate: Date
    public var words = say("Closing Entries")
    public private(set) var income: Guid?
    public private(set) var expenses: Guid?
    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?
    private var reply: GetYearClosing.Reply?
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let when: WhenText
    private let changed: @MainActor () async -> Void

    init(tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (self.tools, self.overview, self.when, self.changed) = (tools, overview, when, changed)
        // Mostly the year that ended last.
        pickedDate = StatementPeriod.lastYear.days(today: when.dayOf(clock.now())).flatMap { when.date(of: $0.to) } ?? clock.now()
    }

    public var day: Day { when.dayOf(pickedDate) }
    public var isKnown: Bool { reply != nil }

    public func load() async {
        let day = day
        do {
            let found = try await tools.call(GetYearClosing(on: day))
            guard day == self.day else { return }
            (reply, trouble) = (found, nil)
            // As the last time.
            if let last = found.past.first {
                (income, expenses) = (income ?? last.income ?? last.expenses, expenses ?? last.expenses ?? last.income)
            }
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: What it says

    public var lines: [Line] {
        (reply?.parts ?? []).map { Line(title: $0.isIncome ? say("Income") : say("Expenses"), amount: AmountText.text($0.amount, currency: $0.currency)) }
    }

    public var past: [Past] { (reply?.past ?? []).map { Past(id: $0.day, day: when.fullDay($0.day), words: $0.words) } }

    public func title(of side: Side) -> String { side == .income ? say("Income goes to") : say("Expenses go to") }

    public func name(on side: Side) -> String {
        let id = side == .income ? income : expenses
        return overview.overview?.accounts.first { $0.id == id }?.name ?? say("Choose")
    }

    public func choices(search: String) -> CategoryList { overview.overview.map { .equity($0, search: search) } ?? CategoryList(nothing: ()) }

    /// The first one is used for both until another one is chosen.
    public func choose(_ account: Guid, for side: Side) {
        if side == .income { income = account } else { expenses = account }
        (income, expenses) = (income ?? account, expenses ?? account)
    }

    /// Beside which a new one belongs.
    public var equity: Overview.Account? {
        let all = overview.overview?.accounts.filter { $0.type == "EQUITY" } ?? []
        return all.first { one in !all.contains { $0.id == one.parentId } }
    }

    // MARK: Doing it

    public var canClose: Bool { !isWorking && income != nil && expenses != nil && reply?.parts.isEmpty == false }

    public func close() async {
        guard let income, let expenses, canClose else { return }
        await run { [day, words] in try await $0.call(CloseYear(on: day, income: income, expenses: expenses, words: words.trimmingCharacters(in: .whitespacesAndNewlines))) }
    }

    public func reopen(_ day: Day) async {
        await run { [asked = self.day] in
            _ = try await $0.call(ReopenYear(on: day))
            return try await $0.call(GetYearClosing(on: asked))
        }
    }

    private func run(_ work: (any ToolCaller) async throws -> GetYearClosing.Reply) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            (reply, problem) = (try await work(tools), nil)
            await changed()
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
        }
    }
}
