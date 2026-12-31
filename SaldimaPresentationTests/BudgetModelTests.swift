// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Budgets, on a real book in a real file. It is June 16, 2027.
@MainActor
@Suite("Budgets on the phone")
struct BudgetModelTests {
    private let phone = Phone()

    private func model(_ fill: @Sendable (BookStore, [String: Guid]) async throws -> Void) async throws -> (model: BudgetModel, overview: OverviewModel, tools: LocalBook) {
        try await phone.addBook(fill)
        return try await open()
    }

    private func open() async throws -> (model: BudgetModel, overview: OverviewModel, tools: LocalBook) {
        let tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let model = BudgetModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when)
        await model.load()
        return (model, overview, tools)
    }

    private func text(_ model: BudgetModel) -> [String] {
        model.sections.flatMap { section in ["# \(section.title): \(section.total.detail), \(section.total.rest)"] + section.rows.map { "\($0.detail), \($0.rest)" } }
    }

    private func day(_ text: String) throws -> Date {
        let day = try #require(Day(text))
        return try #require(phone.when.date(of: day))
    }

    @Test("a budget begins with last year, and says what is left this month")
    func lastYear() async throws {
        let phone = phone
        let (model, _, _) = try await model { store, accounts in
            let bank = try need(accounts, "BANK"), expense = try need(accounts, "EXPENSE"), income = try need(accounts, "INCOME")
            try await phone.post(store, "2026-06-05", "Sale", from: income, to: bank, 900_00)
            try await phone.post(store, "2026-06-30", "Paper", from: bank, to: expense, 100_00)
            try await phone.post(store, "2026-07-01", "Paper", from: bank, to: expense, 20_00)
            try await phone.post(store, "2027-06-02", "Sale", from: income, to: bank, 950_00)
            try await phone.post(store, "2027-06-03", "Paper", from: bank, to: expense, 130_50)
        }
        #expect(model.isKnown && !model.isUsed && model.usualTitle == "Budget 2027")
        #expect(await model.create("Plan", first: try day("2027-01-01"), step: .month, count: 12, start: .lastYear))
        #expect(model.budget?.periods.count == 12 && model.period == 5 && model.periodTitle == "June 2027")
        #expect(text(model) == [
            "# Income: $950.00 of $900.00, $50.00 more", "$950.00 of $900.00, $50.00 more",
            "# Expenses: $130.50 of $100.00, $30.50 over", "$130.50 of $100.00, $30.50 over",
        ])
        #expect(model.sections.map { $0.total.isOver } == [false, true] && model.summary == "$130.50 of $100.00 spent, June 2027")
        await model.choose(period: 6)
        #expect(model.periodTitle == "July 2027" && text(model).last == "$0.00 of $20.00, $20.00 left" && model.summary.hasSuffix("June 2027"))
        await model.choose(period: nil)
        #expect(model.periodTitle == "Whole budget" && text(model).last == "$130.50 of $120.00, $10.50 over" && !model.canGoBack && !model.canGoOn)
        #expect(await model.create("Without a plan", first: try day("2027-01-01"), step: .month, count: 12, start: .empty))
        #expect(text(model).last == "Not planned, $130.50" && model.sections.map(\.total.isOver) == [false, false] && model.sections[1].total.rest == "$130.50")
        await model.delete()
        #expect(await model.create("Even", first: try day("2027-01-01"), step: .month, count: 12, start: .lastYearEven))
        #expect(text(model).last == "$130.50 of $10.00, $120.50 over" && model.budgets.count == 2)
        await model.delete()
        #expect(model.budgets.map(\.name) == ["Plan"] && model.budget?.name == "Plan")
    }

    @Test("the past fills in one account or all, and plans go up by an amount or a percentage")
    func filling() async throws {
        let phone = phone
        let (model, overview, _) = try await model { store, accounts in
            let bank = try need(accounts, "BANK"), expense = try need(accounts, "EXPENSE"), income = try need(accounts, "INCOME")
            try await phone.post(store, "2027-01-05", "Sale", from: income, to: bank, 947_20)
            try await phone.post(store, "2027-02-10", "Paper", from: bank, to: expense, 125_00)
            try await phone.post(store, "2027-03-10", "Paper back", from: expense, to: bank, 15_50)
        }
        let used = try #require(overview.overview).accounts.filter { AmountText.direction($0.balance) != .zero }
        let expense = try #require(used.first { $0.type == "EXPENSE" }).id, income = try #require(used.first { $0.type == "INCOME" }).id
        #expect(await model.create("Next", first: try day("2028-01-01"), step: .month, count: 3, start: .empty))
        await model.choose(period: 0)
        let start = try day("2027-01-01")
        #expect(model.leftToPlan == nil && model.usualPast == start)
        #expect(await !model.fill(nil, from: try day("2020-01-01"), isEven: false, digits: nil))
        #expect(model.problem == "Nothing happened in these days.")
        #expect(await model.fill(nil, from: try day("2027-01-01"), isEven: false, digits: 2))
        func planned() async -> [String] {
            var found: [String] = []
            for period in 0..<3 {
                await model.choose(period: period)
                found.append([income, expense].map { model.row(for: $0)?.planned?.rawValue ?? "-" }.joined(separator: " "))
            }
            return found
        }
        #expect(await planned() == ["950.00 -", "- 130.00", "- -16.00"])
        await model.choose(period: 0)
        #expect(model.leftToPlan == "$950.00")
        // One tenth more, and ten less. Nothing planned stays nothing for a percentage.
        #expect(await model.change("10", how: .percent, for: expense, .all))
        #expect(await planned() == ["950.00 -", "- 143.00", "- -17.60"])
        await model.choose(period: 1)
        #expect(await model.change("-10", how: .add, for: expense, .onwards))
        #expect(await model.change("5.5", how: .add, for: income, .one))
        #expect(await planned() == ["950.00 -", "5.50 133.00", "- -27.60"])
        #expect(await !model.change("ten", how: .add, for: income, .one))
        // The same for each, and only this account.
        #expect(await model.fill(expense, from: try day("2027-01-01"), isEven: true, digits: nil))
        #expect(await planned() == ["950.00 36.50", "5.50 36.50", "- 36.50"])
        await model.choose(period: 1)
        #expect(model.leftToPlan == "\u{2212}$31.00")
    }

    @Test("an amount is planned for one month, for all after it, or for every one, with a note")
    func planning() async throws {
        let (model, overview, _) = try await model { _, _ in }
        #expect(await model.create("Plan", first: try day("2027-01-01"), step: .quarter, count: 4, start: .empty))
        #expect(model.sections.isEmpty && model.isLoaded && model.periodTitle == "Apr 1, 2027 to Jun 30, 2027")
        let expense = try #require(overview.overview?.accounts.first { $0.type == "EXPENSE" && !$0.placeholder })
        let income = try #require(overview.overview?.accounts.first { $0.type == "INCOME" && !$0.placeholder })
        #expect(await model.plan("40", note: "Paper & ink", for: expense.id, .onwards))
        #expect(text(model) == ["# Expenses: $0.00 of $40.00, $40.00 left", "$0.00 of $40.00, $40.00 left"] && model.sections[0].rows[0].note == "Paper & ink")
        #expect(await model.plan("1,000", note: "", for: income.id, .all))
        #expect(model.sections.map(\.title) == ["Income", "Expenses"] && text(model)[1] == "$0.00 of $1,000.00, $1,000.00 to go")
        await model.choose(period: 0)
        #expect(model.sections.first { $0.part == .expenses }?.rows.first?.detail == "Not planned")
        // Nothing takes it away, with its note.
        await model.choose(period: 1)
        #expect(await model.plan("", note: "", for: expense.id, .one))
        #expect(model.sections.first { $0.part == .expenses }?.rows.first.map { $0.detail + $0.note } == "Not planned")
        #expect(await !model.plan("abc", note: "", for: expense.id, .one) && model.problem == "That is not an amount.")
        #expect(await model.change("Better", notes: "For the bank", first: model.firstDate, step: .quarter, count: 2) && model.budget?.name == "Better" && model.budget?.periods.count == 2)
        #expect(await !model.change("", notes: "", first: model.firstDate, step: .quarter, count: 2) && model.problem == "Give the budget a name.")
        // Another launch has it all.
        let again = try await open().model
        #expect(again.budget?.notes == "For the bank" && again.isUsed)
    }

    @Test("a copy is for the year after, and the days of a budget can change")
    func copy() async throws {
        let (model, overview, _) = try await model { _, _ in }
        #expect(await model.create("Budget 2027", first: try day("2027-01-01"), step: .month, count: 12, start: .empty))
        let expense = try #require(overview.overview?.accounts.first { $0.type == "EXPENSE" && !$0.placeholder })
        #expect(await model.plan("40", note: "Paper", for: expense.id, .onwards))
        let next = model.next, old = try #require(model.budget?.id)
        #expect(next.title == "Budget 2028" && phone.when.dayOf(next.first).rawValue == "2028-01-01")
        #expect(await model.create(next.title, first: next.first, step: .week, count: 12, start: .empty, copied: old))
        #expect(model.budgets.count == 2 && model.budget?.name == "Budget 2028" && model.budget?.step == .month && model.periodTitle == "January 2028")
        await model.choose(period: 5)
        #expect(text(model).last == "$0.00 of $40.00, $40.00 left" && model.sections[0].rows[0].note == "Paper")
        #expect(await model.change("Weeks", notes: "", first: try day("2028-02-07"), step: .twoWeeks, count: 12))
        await model.choose(period: 5)
        #expect(model.periodTitle == "Apr 17, 2028 to Apr 30, 2028" && text(model).last == "$0.00 of $40.00, $40.00 left")
        #expect(model.next.title == "Copy of Weeks")
    }

    @Test("nothing is counted twice, and what has no plan is still said")
    func overview() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/budget-desktop.gnucash")
        let store = try BookStore(url: url)
        for budget in try await store.budgets() {
            let book = try await store.budgetBook(budget.guid)
            for section in try book.overview(0...(budget.periodCount - 1)).sections where section.part == .income || section.part == .expenses {
                #expect(try section.rows.map(\.happened).reduce(.zero, Money.add).normalized() == section.happened, "\(budget.name) \(section.part)")
            }
        }
        let year = try #require(try await store.budgets().first { $0.name == "Year 2026" })
        let march = try await store.budgetBook(year.guid).overview(2...2)
        let expenses = try #require(march.sections.first { $0.part == .expenses })
        #expect(try expenses.planned == Money(num: 950, denom: 1) && expenses.rows.map(\.name) == ["Auto", "Gas", "Rent"])
        #expect(march.sections.map(\.part) == [.income, .expenses, .assets, .liabilities, .equity])
        await store.close()
    }
}
