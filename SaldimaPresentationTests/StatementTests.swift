// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// A bank's files on the way into a real book. It is June 16, 2027.
@MainActor
@Suite("Statements and reconciling")
struct StatementTests {
    private let phone = Phone()

    private struct Desk {
        let tools: LocalBook, overview: OverviewModel, review: ReviewModel
        let bank: Guid, expense: Guid, card: Guid
    }

    /// 500.00 in, 80.50 for paper, 20.00 for ink.
    private func desk() async throws -> Desk {
        let found = Mutex<(bank: Guid, expense: Guid, card: Guid)?>(nil)
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME"), expense = try need(accounts, "EXPENSE")
            let card = try await store.createAccount(.init(name: "Visa", type: .credit), ids: phone.ids)
            try await phone.post(store, "2027-05-03", "Sale", from: income, to: bank, 500_00)
            try await phone.post(store, "2027-05-10", "Paper Mill", from: bank, to: expense, 80_50)
            try await phone.post(store, "2027-06-02", "Ink", from: bank, to: expense, 20_00)
            found.withLock { $0 = (bank, expense, card) }
        }
        let ids = try #require(found.withLock { $0 })
        let tools = phone.tools
        let cache = SecureCache(
            files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let review = ReviewModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        return Desk(tools: tools, overview: overview, review: review, bank: ids.bank, expense: ids.expense, card: ids.card)
    }

    private func importing(_ desk: Desk, to account: Guid?, _ files: (String, String)...) async -> ImportModel {
        let model = ImportModel(to: account, tools: desk.tools, overview: desk.overview, clock: phone.clock, when: phone.when) {
            await desk.review.load()
        }
        await model.read(files.map { (name: $0.0, data: Data($0.1.utf8)) })
        return model
    }

    private func reconciling(_ desk: Desk, _ account: Guid) async throws -> ReconcileModel {
        let model = ReconcileModel(
            try #require(desk.overview.account(account)), tools: desk.tools, clock: phone.clock, when: phone.when)
        await model.load()
        return model
    }

    private let may = """
        Date,Description,Amount,Balance
        2027-05-04,ACH SALE 88,500.00,500.00
        2027-05-10,PAPERMILL,-80.50,419.50
        2027-05-20,Coffee,-3.00,416.50
        2027-05-20,Coffee,-3.00,413.50

        """

    @Test("lines wait in Review, what is in the book is offered as a match, and the file is kept")
    func wholeWay() async throws {
        let desk = try await desk()
        let model = await importing(desk, to: desk.bank, ("May.csv", may))
        #expect(model.files.map(\.summary) == ["4 transactions, May 4, 2027 to May 20, 2027"])
        #expect(model.totals?.moneyIn == "$500.00" && model.totals?.moneyOut == "$86.50" && !model.asksForDates)
        await model.add()
        #expect(model.outcome == "4 transactions to review." && model.problem == nil)
        #expect(desk.review.rows.count == 4 && desk.review.matchable == 2 && desk.review.pending == 4)

        await desk.review.matchAll()
        #expect(desk.review.rows.map(\.title) == ["Coffee", "Coffee"])
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.review.confirmReady()
        #expect(desk.review.rows.isEmpty && desk.review.problem == nil)
        let bank = try await desk.tools.call(GetAccountActivity(accountId: desk.bank))
        #expect(bank.entries.count == 5 && bank.balance.rawValue == "393.50")
        // The bank has seen these, and not the ink.
        #expect(bank.entries.map(\.reconcileState) == [.new, .cleared, .cleared, .cleared, .cleared])

        let id = try #require(phone.books.open?.id)
        let folder = try phone.books.file(of: id).deletingLastPathComponent().appendingPathComponent("statements")
        #expect(try Data(contentsOf: folder.appendingPathComponent("May.csv")) == Data(may.utf8))
    }

    @Test("the same file, a longer one and another format of it add nothing twice")
    func again() async throws {
        let desk = try await desk()
        await importing(desk, to: desk.bank, ("May.csv", may)).add()
        let same = await importing(desk, to: desk.bank, ("May again.csv", may))
        await same.add()
        #expect(same.outcome == "Nothing new. 4 came before.")
        await desk.review.skip(try #require(desk.review.rows.first).id)

        let longer = may + "2027-05-20,Coffee,-3.00,410.50\n2027-05-31,Fee,-1.00,409.50\n"
        let next = await importing(desk, to: desk.bank, ("May to June.csv", longer))
        await next.add()
        // The third coffee is one of its own.
        #expect(next.outcome == "2 transactions to review. 4 came before.")
        let quicken = await importing(desk, to: desk.bank, ("May.qif", "!Type:Bank\nD5/20'27\nT-3.00\nPCOFFEE\n^\n"))
        await quicken.add()
        #expect(quicken.outcome == "Nothing new. 1 came before.")
        // In another account it is something else.
        let card = await importing(desk, to: desk.card, ("May.qif", "!Type:CCard\nD5/20'27\nT-3.00\nPCOFFEE\n^\n"))
        await card.add()
        #expect(card.outcome == "1 transaction to review.")
    }

    @Test("a file and the bank service bring the same purchase once, whichever is first", arguments: [true, false])
    func bothWays(fileFirst: Bool) async throws {
        let desk = try await desk()
        let now = Int(phone.clock.now().timeIntervalSince1970)
        phone.bank.addAccount("chk", named: "Checking")
        phone.bank.add("t1", to: "chk", at: now - 2 * 86_400, "-7.00", "BOOKS 0042")
        let claimed = try await desk.tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        _ = try await desk.tools.call(CreateBankLink(
            connectionId: claimed.connectionId, simplefinAccountId: "chk", accountId: desk.bank))
        let file = await importing(desk, to: desk.bank, ("June.csv", "Date,Description,Amount\n2027-06-13,Books,-7.00\n"))
        if fileFirst { await file.add() }
        _ = try await desk.tools.call(SyncBankLinks())
        if !fileFirst { await file.add() }
        await desk.review.load()
        #expect(desk.review.rows.map(\.title) == ["BOOKS 0042"] && desk.review.pending == 1)
    }

    @Test("what was imported from a file before is not offered again by the bank service")
    func fileThenBank() async throws {
        let desk = try await desk()
        await importing(desk, to: desk.bank, ("June.csv", "Date,Description,Amount\n2027-06-13,Books,-7.00\n")).add()
        desk.review.choose(desk.expense, for: try #require(desk.review.rows.first).id)
        await desk.review.confirmReady()
        let now = Int(phone.clock.now().timeIntervalSince1970)
        phone.bank.addAccount("chk", named: "Checking")
        phone.bank.add("t1", to: "chk", at: now - 2 * 86_400, "-7.00", "BOOKS 0042")
        phone.bank.add("t2", to: "chk", at: now - 2 * 86_400, "-7.00", "BOOKS 0043")
        let claimed = try await desk.tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        _ = try await desk.tools.call(CreateBankLink(
            connectionId: claimed.connectionId, simplefinAccountId: "chk", accountId: desk.bank))
        _ = try await desk.tools.call(SyncBankLinks())
        await desk.review.load()
        // Two books, and one of them is there.
        #expect(desk.review.pending == 1)
    }

    @Test("a card whose purchases are positive is turned round, and unclear dates are asked about")
    func cards() async throws {
        let desk = try await desk()
        let text = "Date,Description,Amount\n04/05/2027,Hotel,120.00\n05/05/2027,Taxi,30.00\n06/05/2027,Payment,-50.00\n"
        let model = await importing(desk, to: desk.card, ("card.csv", text))
        #expect(model.isTurnedAround && model.totals?.moneyOut == "$150.00" && model.asksForDates && !model.isDayFirst)
        #expect(model.files[0].summary.hasSuffix("Apr 5, 2027 to Jun 5, 2027"))
        await model.setDayFirst(true)
        #expect(model.files[0].summary.hasSuffix("May 4, 2027 to May 6, 2027"))
        await model.add()
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.review.confirmReady()
        let card = try await desk.tools.call(GetAccountActivity(accountId: desk.card))
        #expect(card.balance.rawValue == "-100.00")
    }

    @Test("somebody finds the entry that came to the bank weeks later")
    func findsByHand() async throws {
        let desk = try await desk()
        await importing(desk, to: desk.bank, ("June.csv", "Date,Description,Amount\n2027-06-14,CHECK 101,-80.50\n2027-06-14,CHECK 102,-81.00\n2027-06-14,IN,80.50\n")).add()
        func row(_ title: String) throws -> Guid { try #require(desk.review.rows.first { $0.title == title }).id }
        #expect(desk.review.matchable == 0)
        let twins = await desk.review.twins(of: try row("CHECK 101"))
        #expect(twins.map(\.title) == ["Paper Mill"])
        // Nothing for another amount, and nothing for money that came in.
        #expect(await desk.review.twins(of: try row("CHECK 102")).isEmpty)
        #expect(await desk.review.twins(of: try row("IN")).isEmpty)
        await desk.review.match(try row("CHECK 101"), with: try #require(twins.first).id)
        #expect(desk.review.problem == nil && desk.review.rows.map(\.title).sorted() == ["CHECK 102", "IN"])
        #expect(try await desk.tools.call(GetAccountActivity(accountId: desk.bank)).balance.rawValue == "399.50")
    }

    @Test("a card that was reconciled can be paid right away")
    func paysCard() async throws {
        let desk = try await desk()
        await importing(desk, to: desk.card, ("May.qif", "!Type:CCard\nD5/20'27\nT-30.00\nPTAXI\n^\n")).add()
        desk.review.choose(desk.expense, for: try #require(desk.review.rows.first).id)
        await desk.review.confirmReady()
        let card = try await reconciling(desk, desk.card)
        card.ending = "30.00"
        #expect(card.canFinish && card.dueText == nil)
        await card.finish()
        #expect(card.isDone && card.dueText == "$30.00")
        // A bank account owes nothing.
        let bank = try await reconciling(desk, desk.bank)
        bank.ending = "399.50"
        await bank.finish()
        #expect(bank.isDone && bank.dueText == nil)
    }

    @Test("a file that cannot be read says why, and the others still go in")
    func unreadable() async throws {
        let desk = try await desk()
        let model = await importing(desk, to: nil, ("letter.txt", "Dear customer"), ("May.csv", may))
        #expect(model.files.map(\.isUsable) == [false, true] && !model.canAdd)
        model.choose(desk.bank)
        #expect(model.accounts.contains { $0.id == desk.card } && !model.accounts.contains { $0.id == desk.expense })
        await model.add()
        #expect(model.outcome == "4 transactions to review.")
    }

    @Test("with the bank's own balance, everything is ticked already, and one tap finishes")
    func reconciles() async throws {
        let desk = try await desk()
        await importing(desk, to: desk.bank, ("May.csv", may)).add()
        await desk.review.matchAll()
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.review.confirmReady()

        let model = try await reconciling(desk, desk.bank)
        #expect(model.question.hasPrefix("2027-05-20") && model.ending == "413.50" && model.starting == "$0.00")
        #expect(model.rows.count == 4 && model.areAllTicked && model.difference == "$0.00" && model.canFinish)
        model.tick(model.rows[0].id)
        #expect(!model.canFinish && model.difference == "$500.00")
        model.tick(model.rows[0].id)
        await model.finish()
        #expect(model.isDone && model.problem == nil)

        let bank = try await desk.tools.call(GetAccountActivity(accountId: desk.bank))
        #expect(bank.entries.filter { $0.reconcileState == .reconciled }.count == 4)
        let next = try await reconciling(desk, desk.bank)
        #expect(next.starting == "$413.50" && next.lastReconciled == "Reconciled through May 20, 2027")
        #expect(next.question.hasPrefix("2027-06-16") && next.rows.map(\.title) == ["Ink"] && next.ending.isEmpty)
        // The other side is an expense, which no bank confirms.
        let expense = try await desk.tools.call(GetAccountActivity(accountId: desk.expense))
        #expect(expense.entries.allSatisfy { $0.reconcileState == .new })
    }

    @Test("by hand: only the right balance can be finished, and ticks can wait for another day")
    func byHand() async throws {
        let desk = try await desk()
        let model = try await reconciling(desk, desk.bank)
        #expect(!model.canFinish && model.difference == nil && model.rows.allSatisfy { !$0.isTicked })
        // Everything together fits, so it is ticked.
        model.ending = "399.50"
        #expect(model.areAllTicked && model.canFinish)
        model.ending = "419.50"
        #expect(!model.canFinish && model.difference == "$419.50")
        for row in model.rows where row.title != "Ink" { model.tick(row.id) }
        #expect(model.canFinish)
        await model.keepForLater()
        #expect(model.isDone)

        let later = try await reconciling(desk, desk.bank)
        #expect(later.rows.filter(\.isTicked).map(\.title) == ["Sale", "Paper Mill"])
        // A wrong balance is refused, whatever a screen may think.
        let reply = try await desk.tools.call(GetReconciliation(accountId: desk.bank, through: Day("2027-06-16")!))
        await #expect(throws: ToolFailure.self) {
            try await desk.tools.call(Reconcile(
                accountId: desk.bank, through: Day("2027-06-16")!, ending: Amount("1.00"),
                splitIds: reply.lines.map(\.splitId), finish: true))
        }
        #expect(try await desk.tools.call(GetReconciliation(accountId: desk.bank, through: Day("2027-06-16")!)) == reply)
        await #expect(throws: ToolFailure.self) {
            try await desk.tools.call(GetReconciliation(accountId: desk.expense, through: Day("2027-06-16")!))
        }
    }

    @Test("a fee that only the statement knows is entered from there, and is ticked")
    func missing() async throws {
        let desk = try await desk()
        let model = try await reconciling(desk, desk.bank)
        #expect(model.missing == nil)
        model.ending = "395.00"
        model.tickAll(true)
        let missing = try #require(model.missing)
        #expect(missing.amount == "4.50" && !missing.comesIn)
        model.startEntering()
        _ = try await desk.tools.call(CreateEntry(
            id: phone.ids.guid(), date: Day("2027-06-16")!, description: "Fee",
            sides: [.init(accountId: desk.bank, amount: Amount("-4.50")!), .init(accountId: desk.expense, amount: Amount("4.50")!)]))
        await model.endEntering()
        #expect(model.isBalanced && model.missing == nil && model.rows.count == 4)
        // One that is deleted is gone from the list.
        let fee = try #require(model.rows.first { $0.title == "Fee" }), header = try #require(model.header(of: fee.id))
        _ = try await desk.tools.call(DeleteEntry(transactionId: header.id))
        await model.load()
        #expect(model.rows.count == 3 && !model.isBalanced)
    }

    @Test("one statement for an account and those inside it, which the book remembers")
    func inside() async throws {
        let desk = try await desk()
        let store = try await desk.tools.opened().store
        let inner = try await store.createAccount(.init(name: "Savings", type: .bank, parentGuid: desk.bank), ids: phone.ids)
        try await phone.post(store, "2027-06-03", "Put aside", from: desk.bank, to: inner, 100_00)
        await desk.overview.refresh()
        let alone = try await reconciling(desk, desk.bank)
        #expect(alone.hasInside && !alone.isInside && alone.rows.count == 4)
        alone.isInside = true
        await alone.load()
        #expect(alone.rows.count == 5)
        alone.ending = "399.50"
        alone.tickAll(true)
        #expect(alone.canFinish)
        await alone.finish()
        #expect(alone.isDone && alone.problem == nil)
        #expect(try await store.reconcilesInside(desk.bank) == true)
        let next = try await reconciling(desk, desk.bank)
        #expect(next.isInside && next.starting == "$399.50" && next.rows.isEmpty)
        #expect(try await !reconciling(desk, inner).hasInside)
    }

    @Test("no bank has seen what the demo book makes up")
    func demo() async throws {
        let demo = try await phone.books.makeDemo(today: "2027-06-16", ids: phone.ids)
        let url = phone.root.appendingPathComponent("demo.gnucash")
        try FileManager.default.createDirectory(at: phone.root, withIntermediateDirectories: true)
        try demo.write(to: url)
        let store = try BookStore(url: url)
        let sides = try await store.transactions().flatMap(\.splits)
        #expect(!sides.isEmpty && sides.allSatisfy { $0.reconcileState == "n" })
        await store.close()
    }

    @Test("on a card, what is owed is a positive number")
    func debt() async throws {
        let desk = try await desk()
        await importing(desk, to: desk.card, ("c.csv", "Date,Description,Amount\n2027-05-04,Hotel,-120.00\n2027-05-06,Taxi,-30.00\n")).add()
        for row in desk.review.rows { desk.review.choose(desk.expense, for: row.id) }
        await desk.review.confirmReady()
        await desk.overview.refreshAfterChange()
        let model = try await reconciling(desk, desk.card)
        model.ending = "150"
        #expect(model.endingTitle == "Balance owed" && model.rows.map(\.amount) == ["$120.00", "$30.00"])
        #expect(model.canFinish)
        await model.finish()
        #expect(try await reconciling(desk, desk.card).starting == "$150.00")
    }
}
