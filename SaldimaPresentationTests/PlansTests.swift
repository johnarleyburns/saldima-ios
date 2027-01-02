// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Scheduled transactions, on a real book in a real file. It is June 16, 2027, a Wednesday.
@MainActor
@Suite("Scheduled transactions on the phone")
struct PlansTests {
    private let phone = Phone()

    private struct Desk {
        let tools: LocalBook, overview: OverviewModel, plans: PlansModel, cache: SecureCache
        let bank: Guid, expense: Guid, income: Guid
    }

    private func desk() async throws -> Desk {
        try await phone.addBook { store, accounts in
            try await phone.post(store, "2027-02-01", "Sale", from: try need(accounts, "INCOME"), to: try need(accounts, "BANK"), 500_00)
            try await phone.post(store, "2027-03-01", "Paper", from: try need(accounts, "BANK"), to: try need(accounts, "EXPENSE"), 80_50)
        }
        let tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let used = try #require(overview.overview).accounts.filter { AmountText.direction($0.balance) != .zero }
        func id(_ type: String) throws -> Guid { try #require(used.first { $0.type == type }).id }
        return Desk(
            tools: tools, overview: overview, plans: PlansModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when), cache: cache,
            bank: try id("BANK"), expense: try id("EXPENSE"), income: try id("INCOME"))
    }

    private func form(_ desk: Desk, _ what: String, _ amount: String, on day: String) throws -> EntryModel {
        let model = EntryModel(
            in: nil, repeats: RepeatModel(when: phone.when), tools: desk.tools, overview: desk.overview, cache: desk.cache, clock: phone.clock, ids: phone.ids, when: phone.when)
        (model.what, model.amount) = (what, amount)
        model.choose(desk.expense, for: .other)
        model.choose(desk.bank, for: .money)
        let first = try #require(Day(day))
        model.pickedDate = try #require(phone.when.date(of: first))
        return model
    }

    private func change(_ desk: Desk, _ name: String) throws -> EntryModel {
        let row = try #require(desk.plans.all.first { $0.title == name })
        return EntryModel(planned: row.plan, tools: desk.tools, overview: desk.overview, cache: desk.cache, ids: phone.ids, when: phone.when)
    }

    @Test("the rent is due each month, one after the other, and is entered or skipped")
    func rent() async throws {
        let desk = try await desk(), plans = desk.plans
        await plans.load()
        #expect(plans.isKnown && !plans.isUsed && plans.waiting == 0)
        let form = try form(desk, "Rent", "1,200", on: "2027-04-01")
        #expect(form.canSave && form.isNew)
        await form.save()
        #expect(form.isSaved && form.problem == nil)
        await plans.load()
        #expect(plans.due.map(\.title) == ["Rent"] && plans.due.map(\.subtitle) == ["Apr 1, and 2 more"] && plans.due.first?.amount == "$1,200.00")
        #expect(plans.ready == 3 && plans.waiting == 1 && plans.summary == "1 is due")
        await plans.enter(try #require(plans.due.first))
        #expect(plans.problem == nil && plans.due.map(\.subtitle) == ["May 1, and 1 more"])
        await plans.skip(try #require(plans.due.first))
        await plans.enterAll()
        #expect(plans.due.isEmpty && plans.problem == nil && plans.summary == "Next: Rent, Jul 1")
        #expect(plans.all.map(\.subtitle) == ["Every month \u{B7} next Jul 1"])
        let found = try await desk.tools.call(SearchTransactions(query: "Rent")).transactions
        #expect(found.map(\.date.rawValue).sorted() == ["2027-04-01", "2027-06-01"])
        // Sent again by a finger that was faster than the screen.
        await #expect(throws: ToolFailure.self) { try await desk.tools.call(EnterPlanned(plan: plans.all[0].plan.id, day: Day("2027-06-01")!)) }
    }

    @Test("what needs no asking is entered when the app is opened, once")
    func automatic() async throws {
        let desk = try await desk(), plans = desk.plans
        let form = try form(desk, "Web site", "12", on: "2027-06-10")
        form.repeats?.often = .daily
        form.repeats?.every = 3
        form.repeats?.entersItself = true
        await form.save()
        await plans.enterAutomatic()
        #expect(plans.entered == "3 scheduled transactions were entered by themselves.")
        #expect(plans.due.isEmpty && plans.all.first?.subtitle == "Every 3 days \u{B7} next Jun 19")
        await plans.enterAutomatic()
        #expect(try await desk.tools.call(SearchTransactions(query: "Web site")).transactions.count == 3)
    }

    @Test("a formula is worked out, and a letter in it is asked for")
    func formulas() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/formula-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Formulas.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools, cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let plans = PlansModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        await plans.load()
        func row(_ name: String) throws -> PlansModel.Row { try #require(plans.due.first { $0.title == name }) }
        let loan = try row("Loan")
        #expect(loan.amount == "$103.28" && loan.isReady && plans.canEnter(loan) && !loan.plan.isPlain)
        await plans.enter(loan)
        #expect(plans.problem == nil)
        let hours = try row("Hours")
        #expect(hours.amount.isEmpty && !hours.isReady && hours.plan.asks == ["extra", "hours"] && !plans.canEnter(hours))
        plans["hours", of: hours] = "7.5"
        #expect(!plans.canEnter(hours))
        plans["extra", of: hours] = "1 / 0"
        #expect(plans.canEnter(hours))
        await plans.enter(hours)
        #expect(plans.problem == "No amount comes out of that. Check the numbers." && plans["hours", of: hours] == "7.5")
        plans["extra", of: hours] = "2 + 1"
        await plans.enter(hours)
        #expect(plans.problem == nil && plans["hours", of: hours].isEmpty)
        let made = try #require(try await tools.call(SearchTransactions(query: "Hours")).transactions.first)
        #expect(made.date.rawValue == "2026-01-05" && made.splits.contains { $0.amount.rawValue == "194.25" })
        #expect(try !row("Broken").plan.canEnter)
        // The one that was put off, and nothing of what came after it.
        #expect(plans.due.filter { $0.title == "Postponed" }.map(\.amount).first == "$3.75")
        #expect(Set(plans.due.map(\.id)).count == plans.due.count)
    }

    @Test("a formula is typed in the form, asked for when it is due, and changed again")
    func typing() async throws {
        let desk = try await desk(), plans = desk.plans
        let new = try form(desk, "Cleaning", "hours * 25.50", on: "2027-06-10")
        #expect(!new.canSave)
        new.usesFormulas = true
        #expect(new.canSave)
        new.amount = "hours * (25.50"
        #expect(!new.canSave)
        new.amount = "hours * 25.50"
        await new.save()
        #expect(new.isSaved && new.problem == nil)
        await plans.load()
        let row = try #require(plans.due.first)
        #expect(row.amount.isEmpty && row.plan.asks == ["hours"] && row.plan.canEnter && !row.plan.isPlain)
        plans["hours", of: row] = "2"
        await plans.enter(row)
        #expect(plans.problem == nil)
        let made = try #require(try await desk.tools.call(SearchTransactions(query: "Cleaning")).transactions.first)
        #expect(made.splits.contains { $0.accountGuid == desk.expense && $0.amount.rawValue == "51.00" })

        // Only the words, and the formulas stay.
        let words = try change(desk, "Cleaning")
        #expect(words.usesFormulas && words.amount == "hours * 25.50" && words.kind == .expense && !words.hasChanges && words.canChangeSides)
        words.what = "Window cleaning"
        await words.save()
        await plans.load()
        #expect(plans.all.first?.plan.description == "Window cleaning" && plans.all.first?.plan.asks == ["hours"])
        // Two lines, of which one takes the rest.
        let lines = try change(desk, "Window cleaning")
        lines.addLine()
        lines.choose(desk.expense, for: .line(lines.lines[0]))
        lines.choose(desk.income, for: .line(lines.lines[1]))
        #expect(!lines.canSave || lines.difference == nil)
        lines[amount: lines.lines[1]] = "3 + i"
        await lines.save()
        #expect(lines.isSaved && lines.problem == nil)
        await plans.load()
        let sides = try #require(plans.all.first?.plan.sides)
        #expect(sides.map(\.debit) == ["hours * 25.50 - (3 + i)", "3 + i", ""] && sides.last?.credit == "hours * 25.50")
        // And back to a number.
        let plain = try change(desk, "Window cleaning")
        plain.removeLine(plain.lines[1])
        plain.usesFormulas = false
        plain.amount = "40"
        await plain.save()
        await plans.load()
        #expect(plans.all.first?.plan.isPlain == true && plans.all.first?.amount == "$40.00")
    }

    @Test("a loan is three numbers, and each payment has its own interest")
    func loan() async throws {
        let desk = try await desk(), plans = desk.plans
        let form = try form(desk, "House", "", on: "2027-05-10")
        var loan = try #require(form.newLoan)
        #expect(loan.perYear == 12 && loan.formulas == nil && loan.payment(currency: "USD") == nil)
        (loan.owed, loan.percent, loan.payments) = ("1200", "6", "12")
        #expect(loan.payment(currency: "USD") == "$103.28")
        form.take(loan)
        #expect(form.isSplit && form.usesFormulas && !form.canSave && form.repeats?.ending == .afterTimes && form.repeats?.times == 12)
        // What was chosen before is the category of the interest, so only the debt is missing.
        #expect(form.account(on: .line(form.lines[1])) == desk.expense && form.account(on: .line(form.lines[0])) == nil)
        #expect(form.paysBack(form.lines[0]) && !form.paysBack(form.lines[1]))
        form.choose(desk.income, for: .line(form.lines[0]))
        await form.save()
        #expect(form.isSaved && form.problem == nil)
        await plans.load()
        #expect(plans.due.first?.amount == "$103.28" && plans.ready == 2)
        await plans.enterAll()
        let made = try await desk.tools.call(SearchTransactions(query: "House")).transactions.sorted { $0.date < $1.date }
        #expect(made.map { one in one.splits.first { $0.accountGuid == desk.expense }?.amount.rawValue } == ["6.00", "5.51"])
        #expect(made.map { one in one.splits.first { $0.accountGuid == desk.income }?.amount.rawValue } == ["97.28", "97.77"])
        // Every second week makes 26 payments a year, and every fifth month no whole number.
        form.repeats?.often = .weekly
        form.repeats?.every = 2
        #expect(form.newLoan?.perYear == 26)
        form.repeats?.often = .monthly
        form.repeats?.every = 5
        #expect(form.newLoan == nil)
    }

    @Test("a plan is changed with the same form, and says so when it is off")
    func changing() async throws {
        let desk = try await desk(), plans = desk.plans
        let new = try form(desk, "Gym", "30", on: "2027-07-05")
        new.repeats?.second = 20
        new.repeats?.ending = .afterTimes
        new.repeats?.times = 5
        await new.save()
        await plans.load()
        let form = try change(desk, "Gym"), repeats = try #require(form.repeats)
        #expect(!form.isNew && !form.hasChanges && !form.canSave && form.amount == "30.00" && form.kind == .expense)
        #expect(repeats.second == 20 && repeats.ending == .afterTimes && repeats.times == 5)
        (repeats.isOn, repeats.name, form.amount) = (false, "Sports", "35")
        #expect(form.canSave)
        await form.save()
        await plans.load()
        #expect(plans.all.map(\.title) == ["Sports"] && plans.all.first?.subtitle == "Every month \u{B7} Off" && plans.all.first?.amount == "$35.00")
        #expect(plans.all.first?.plan.description == "Gym" && plans.all.first?.plan.rules.count == 2)
        await plans.delete(try #require(plans.all.first).plan)
        #expect(!plans.isUsed && plans.problem == nil)
    }

    @Test("the last day cannot come before the first")
    func order() async throws {
        let desk = try await desk(), form = try form(desk, "Loan", "10", on: "2027-07-05")
        form.repeats?.ending = .onDay
        form.repeats?.setLast(try #require(phone.when.date(of: Day("2027-07-04")!)))
        await form.save()
        #expect(!form.isSaved && form.problem == "The last day is before the first one.")
    }

    @Test("the form says each rule that GnuCash's own form can say, and reads it back")
    func rules() throws {
        func rule(_ period: Plan.Rule.Period, _ day: String, _ every: Int = 1, _ weekend: Plan.Rule.Weekend = .none) -> Plan.Rule {
            .init(period, every: every, start: Day(day)!, weekend: weekend)
        }
        let all: [(String, [Plan.Rule])] = [
            ("2027-01-31", [rule(.month, "2027-01-31", 1, .back)]), ("2027-01-31", [rule(.endOfMonth, "2027-01-31")]),
            ("2027-01-05", [rule(.month, "2027-01-05"), rule(.month, "2027-01-20")]), ("2027-01-20", [rule(.month, "2027-01-20"), rule(.month, "2027-02-05")]),
            ("2027-01-15", [rule(.month, "2027-01-15"), rule(.endOfMonth, "2027-01-31")]), ("2027-01-12", [rule(.nthWeekday, "2027-01-12")]),
            ("2027-01-29", [rule(.lastWeekday, "2027-01-29", 3)]), ("2027-01-04", [rule(.week, "2027-01-04"), rule(.week, "2027-01-07")]),
            ("2027-01-02", [rule(.week, "2027-01-02", 2)]), ("2027-08-15", [rule(.year, "2027-08-15", 1, .forward)]), ("2027-01-01", [rule(.day, "2027-01-01", 10)]),
            ("2027-09-09", [rule(.once, "2027-09-09")]), ("2027-01-31", [rule(.month, "2027-01-31"), rule(.month, "2027-02-15")]),
        ]
        for (first, rules) in all {
            let model = RepeatModel(plan(from: first, rules), when: phone.when)
            #expect(model.often != .several && !model.hasChanges, "\(first)")
            #expect(model.rules(from: Day(first)!) == rules, "\(first)")
        }
        // Three in a month take a list of rules.
        let three = [rule(.month, "2027-01-01"), rule(.month, "2027-01-10"), rule(.month, "2027-01-20")]
        let model = RepeatModel(plan(from: "2027-01-01", three), when: phone.when)
        #expect(model.often == .several && !model.hasChanges && model.rules(from: Day("2027-01-01")!) == three)
        model.change(1, period: .nthWeekday, every: 2)
        model.removeRule(at: 2)
        #expect(model.hasChanges && model.rules(from: Day("2027-01-01")!) == [three[0], rule(.nthWeekday, "2027-01-10", 2)])
        #expect(model.title(.nthWeekday, of: model.rules[1]) == "Monthly: Second Sunday")
        // What was chosen so far begins the list, and a rule that the day cannot keep becomes a plain one.
        let other = RepeatModel(plan(from: "2027-01-31", [rule(.endOfMonth, "2027-01-31")]), when: phone.when)
        other.choose(.several, from: Day("2027-01-31")!)
        #expect(other.rules == [rule(.endOfMonth, "2027-01-31")])
        other.change(0, start: other.date(of: rule(.month, "2027-02-10")))
        #expect(other.rules == [rule(.month, "2027-02-10")])
    }

    private func plan(from first: String, _ rules: [Plan.Rule]) -> Plan {
        Plan(
            id: phone.ids.guid(), name: "Any", description: "Any", number: "", notes: "", isOn: true, entersItself: false, daysAhead: 0, remindDays: 0,
            start: Day(first)!, next: nil, end: .never, rules: rules, sides: [], isPlain: true)
    }

    @Test("what can stay the same from month to month depends on the first day")
    func months() throws {
        let model = RepeatModel(when: phone.when), first = Day("2027-01-26")!
        #expect(model.monthlyChoices(from: first).map { model.title($0, from: first) } == ["Day 26", "Fourth Tuesday", "Last Tuesday"])
        model.choose(.lastWeekday)
        #expect(model.monthly(from: first) == .lastWeekday && model.monthly(from: Day("2027-01-05")!) == .sameDay)
        #expect(model.monthlyChoices(from: Day("2027-01-31")!) == [.sameDay, .lastDay, .lastWeekday])
        model.often = .weekly
        model.turn(weekday: 5, from: first)
        #expect(model.rules(from: first).map(\.start.rawValue) == ["2027-01-26", "2027-01-29"])
        model.turn(weekday: 2, from: first)
        model.turn(weekday: 5, from: first)
        #expect(model.isOn(weekday: 5, from: first) && model.everyText == "Every week")
    }

    @Test("shares are bought again and again for the same money, at the price of the day")
    func shares() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/portfolio-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Portfolio.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools, cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let accounts = try #require(overview.overview).accounts, share = try #require(accounts.first { $0.isShares == true }), bank = try #require(accounts.first { $0.type == "BANK" })
        let form = EntryModel(in: nil, repeats: RepeatModel(when: phone.when), tools: tools, overview: overview, cache: cache, clock: phone.clock, ids: phone.ids, when: phone.when)
        form.kind = .transfer
        (form.what, form.amount) = ("Savings plan", "250")
        #expect(form.choices(for: .other).sections.flatMap(\.rows).contains { $0.id == share.id })
        form.choose(bank.id, for: .money)
        form.choose(share.id, for: .other)
        form.pickedDate = try #require(phone.when.date(of: Day("2027-06-01")!))
        #expect(form.canSave)
        await form.save()
        #expect(form.problem == nil && form.isSaved)
        let plans = PlansModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        await plans.load()
        let row = try #require(plans.all.first { $0.title == "Savings plan" })
        #expect(plans.canEnter(row) && row.amount == "$250.00", "\(row.amount)")
        let before = try await tools.opened().store.holding(in: share.id, through: "2027-06-30").count
        _ = try await tools.call(EnterPlanned(plan: row.plan.id, day: Day("2027-06-01")!))
        let after = try await tools.opened().store.holding(in: share.id, through: "2027-06-30").count, more = try Money.subtract(after, before)
        #expect(more.num > 0 && more.denom <= 1_000_000, "\(more)")
        // An entry by itself still has to say how many.
        let once = EntryModel(in: nil, tools: tools, overview: overview, cache: cache, clock: phone.clock, ids: phone.ids, when: phone.when)
        once.kind = .transfer
        #expect(!once.choices(for: .other).sections.flatMap(\.rows).contains { $0.id == share.id })
    }

    @Test("the last Friday beside the 15th, as GnuCash can say it")
    func lastWeekday() throws {
        let first = try #require(Day("2027-06-15")), model = RepeatModel(when: phone.when)
        #expect(model.secondChoices.count == 39 && model.secondTitle(-6) == "Last Friday")
        model.second = -6
        let rules = model.rules(from: first)
        #expect(rules.map(\.period) == [.month, .lastWeekday] && rules.map(\.start.rawValue) == ["2027-06-15", "2027-06-25"])
        let plan = Plan(
            id: phone.ids.guid(), name: "Pay", description: "Pay", number: "", notes: "", isOn: true, entersItself: false, daysAhead: 0, remindDays: 0, start: first, next: nil, end: .never, rules: rules,
            sides: [], isPlain: true)
        let again = RepeatModel(plan, when: phone.when)
        #expect(again.often != .several && again.second == -6)
    }
}
