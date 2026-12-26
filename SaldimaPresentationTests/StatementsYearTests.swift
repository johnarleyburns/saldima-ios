// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Many statements at once. It is June 16, 2027.
@MainActor
@Suite("A year of statements")
struct StatementsYearTests {
    private let phone = Phone()
    private typealias Line = PretendModel.Line

    private struct Desk {
        let tools: LocalBook, overview: OverviewModel, review: ReviewModel, statements: StatementsModel
        let bank: Guid, card: Guid, expense: Guid, income: Guid
    }

    private func desk() async throws -> Desk {
        let found = Mutex<(card: Guid, bank: Guid, expense: Guid, income: Guid)?>(nil)
        try await phone.addBook { store, accounts in
            let card = try await store.createAccount(.init(name: "Visa", type: .credit), ids: phone.ids)
            let all = (card, try need(accounts, "BANK"), try need(accounts, "EXPENSE"), try need(accounts, "INCOME"))
            found.withLock { $0 = all }
        }
        let ids = try #require(found.withLock { $0 })
        let tools = phone.tools
        let cache = SecureCache(
            files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let review = ReviewModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        await review.load()
        return Desk(
            tools: tools, overview: overview, review: review,
            statements: StatementsModel(tools: tools, review: review, clock: phone.clock, when: phone.when),
            bank: ids.bank, card: ids.card, expense: ids.expense, income: ids.income)
    }

    private func take(_ desk: Desk, _ account: Guid, _ files: [(name: String, data: Data)]) async {
        let model = ImportModel(
            to: account, tools: desk.tools, overview: desk.overview, clock: phone.clock, when: phone.when, pages: FakePages())
        await model.read(files)
        await model.read(with: FakeAssistant { try PretendModel.answer($0) })
        #expect(model.unread == 0 && model.gaps.isEmpty)
        await model.add()
        await desk.statements.load()
    }

    private let jan = [Line(day: "2027-01-04", text: "PAYROLL", cents: 2_000_00), Line(day: "2027-01-20", text: "VISA PAYMENT", cents: -150_00)]
    private let feb = [Line(day: "2027-02-04", text: "RENT", cents: -900_00)]
    private var bankFiles: [(name: String, data: Data)] {
        [
            ("Feb.pdf", PretendModel.pdf(from: "2027-02-01", to: "2027-02-28", opening: 1_850_00, feb)),
            ("Jan.pdf", PretendModel.pdf(from: "2027-01-01", to: "2027-01-31", opening: 0, jan)),
        ]
    }

    @Test("month by month, the oldest first, and only what comes out right")
    func inOrder() async throws {
        let desk = try await desk()
        await take(desk, desk.bank, bankFiles)
        let model = desk.statements
        #expect(model.sections.map { $0.rows.map(\.title) } == [["January 2027", "February 2027"]])
        #expect(model.sections[0].rows.map(\.state) == [.undecided(2), .undecided(1)] && model.ready == 0)
        #expect(model.sections[0].rows.map(\.closing) == ["$1,850.00", "$950.00"])
        await model.saveReady()
        #expect(model.reconciled == 0 && model.outcome == nil)
        func choose(_ title: String, _ account: Guid) throws {
            desk.review.choose(account, for: try #require(desk.review.rows.first { $0.title == title }).id)
        }
        // February alone has to wait for January.
        try choose("RENT", desk.expense)
        #expect(model.sections[0].rows.map(\.state) == [.undecided(2), .waits])
        try choose("PAYROLL", desk.income)
        try choose("VISA PAYMENT", desk.card)
        #expect(model.ready == 2 && model.open(model.sections[0].rows[0].id).map(\.title) == ["PAYROLL", "VISA PAYMENT"])
        await model.saveReady()
        #expect(model.problem == nil && model.outcome == "2 statements are saved and reconciled." && model.reconciled == 2)
        let after = try await desk.tools.call(GetReconciliation(accountId: desk.bank, through: Day("2027-06-16")!))
        #expect(after.starting.rawValue == "950.00" && after.lines.isEmpty && after.lastReconciled?.rawValue == "2027-02-28")
    }

    @Test("a card payment on two statements is one transfer")
    func transfer() async throws {
        let desk = try await desk()
        await take(desk, desk.bank, [bankFiles[1]])
        // The card gets it five days later.
        let card = [Line(day: "2027-01-05", text: "HOTEL", cents: 200_00), Line(day: "2027-01-25", text: "PAYMENT THANK YOU", cents: -150_00)]
        await take(desk, desk.card, [("Visa.pdf", PretendModel.pdf(from: "2027-01-01", to: "2027-01-31", opening: 0, card, isOwed: true))])
        for (title, account) in [("PAYROLL", desk.income), ("VISA PAYMENT", desk.card), ("HOTEL", desk.expense), ("PAYMENT THANK YOU", desk.bank)] {
            desk.review.choose(account, for: try #require(desk.review.rows.first { $0.title == title }).id)
        }
        await desk.statements.saveReady()
        #expect(desk.statements.problem == nil && desk.statements.reconciled == 2)
        let bank = try await desk.tools.call(GetAccountActivity(accountId: desk.bank))
        let visa = try await desk.tools.call(GetAccountActivity(accountId: desk.card))
        #expect(bank.entries.count == 2 && bank.balance.rawValue == "1850.00")
        #expect(visa.entries.count == 2 && visa.balance.rawValue == "-50.00")
    }

    @Test("a wrong starting point is named, and later months are left alone")
    func wrongStart() async throws {
        let desk = try await desk()
        let mar = PretendModel.pdf(from: "2027-03-01", to: "2027-03-31", opening: 950_00, [Line(day: "2027-03-02", text: "FEE", cents: -1_00)])
        await take(desk, desk.bank, [bankFiles[0], ("Mar.pdf", mar)])
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.statements.saveReady()
        #expect(desk.statements.problem?.contains("0.00") == true && desk.statements.problem?.contains("1850.00") == true)
        #expect(desk.statements.reconciled == 0 && desk.review.rows.map(\.title) == ["FEE"])
        let states = try await desk.tools.call(GetAccountActivity(accountId: desk.bank)).entries.map(\.reconcileState)
        #expect(states == [.cleared])
    }

    @Test("everything can be taken back, and saved again")
    func undo() async throws {
        let desk = try await desk()
        await take(desk, desk.bank, bankFiles)
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.statements.saveReady()
        #expect(desk.statements.reconciled == 2 && desk.statements.undo != nil)
        await desk.statements.goBack()
        #expect(desk.statements.problem == nil && desk.statements.reconciled == 0 && desk.statements.undo == nil)
        #expect(try await desk.tools.call(GetAccountActivity(accountId: desk.bank)).entries.isEmpty)
        #expect(desk.review.pending == 3)
        await desk.review.load()
        #expect(Set(desk.review.rows.map(\.title)) == ["PAYROLL", "VISA PAYMENT", "RENT"])
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.statements.saveReady()
        #expect(desk.statements.reconciled == 2)
    }

    @Test("what is in the book, or came in a file before, is not added again, and a month without anything is one too")
    func again() async throws {
        let desk = try await desk()
        _ = try await desk.tools.call(AddStatement(
            accountId: desk.bank, lines: [.init(date: Day("2027-01-04")!, amount: Amount("2000.00")!, text: "Payroll")], balance: nil,
            file: Data("csv".utf8), fileName: "old.csv"))
        await desk.review.load()
        desk.review.choose(desk.income, for: try #require(desk.review.rows.first).id)
        await desk.review.confirmReady()
        await take(desk, desk.bank, bankFiles + [("Mar.pdf", PretendModel.pdf(from: "2027-03-01", to: "2027-03-31", opening: 950_00, []))])
        #expect(desk.review.rows.count == 2)
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.statements.saveReady()
        #expect(desk.statements.problem == nil)
        #expect(desk.statements.reconciled == desk.statements.total && desk.statements.total == 4)
        #expect(try await desk.tools.call(GetAccountActivity(accountId: desk.bank)).entries.count == 3)
    }

    @Test("the list of statements goes with every copy of the book")
    func copies() async throws {
        let desk = try await desk()
        await take(desk, desk.bank, bankFiles)
        let copy = try phone.books.archive(try #require(phone.books.open).id, clock: phone.clock)
        let other = Phone()
        _ = try await other.books.add(copy, named: "copy.zip", clock: other.clock, ids: other.ids)
        #expect(try await other.tools.call(ListStatements()).statements == desk.tools.call(ListStatements()).statements)
    }
}
