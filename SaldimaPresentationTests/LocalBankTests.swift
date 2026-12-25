// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// Banks, asked by the phone itself. It is the first moment of
/// June 16, 2027.
@Suite("Banks on this phone")
struct LocalBankTests {
    private let phone = Phone()
    private var now: Int { Int(phone.clock.now().timeIntervalSince1970) }
    private func ago(_ days: Int) -> Int { now - days * 86_400 }

    /// A book with one bank account, and what is in it: a sale 40 days ago, and
    /// 80.50 for paper three days ago.
    private func book() async throws -> (bank: Guid, income: Guid, expense: Guid) {
        let found = Mutex<(bank: Guid, income: Guid, expense: Guid)?>(nil)
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME")
            let expense = try need(accounts, "EXPENSE")
            try await phone.post(store, "2027-05-06", "Sale", from: income, to: bank, 500_00)
            try await phone.post(store, "2027-06-12", "Paper Mill Supplies", from: bank, to: expense, 80_50)
            found.withLock { $0 = (bank, income, expense) }
        }
        return try #require(found.withLock { $0 })
    }

    private func linked(_ tools: LocalBook, to account: Guid) async throws -> Guid {
        phone.bank.addAccount("chk", named: "Everyday Checking")
        let claimed = try await tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        #expect(claimed.bankAccounts.map(\.name) == ["Everyday Checking"])
        #expect(claimed.eligibleAccounts.map(\.accountId) == [account])
        return try await tools.call(CreateBankLink(
            connectionId: claimed.connectionId, simplefinAccountId: "chk", accountId: account)).linkId
    }

    private func pending(_ tools: LocalBook) async throws -> [PendingBankTransaction] {
        try await tools.call(ListPendingBankTransactions()).items
    }

    @Test("connects with a token, keeps the address in the Keychain only, and brings what is new")
    func wholeWay() async throws {
        let accounts = try await book()
        let tools = phone.tools
        let link = try await linked(tools, to: accounts.bank)
        phone.bank.add("t1", to: "chk", at: ago(1), "-12.5", "PAPER MILL SUPPLIES 0042")
        phone.bank.add("t2", to: "chk", at: 0, "-99.00", "Not posted yet")

        let reply = try await tools.call(SyncBankLinks())
        #expect(reply.results == [.init(linkId: link, status: .synced, new: 1)])
        let item = try #require(try await pending(tools).first)
        #expect(item.amount.rawValue == "-12.50")
        #expect(item.date.rawValue == "2027-06-15")
        #expect(item.accountId == accounts.bank)
        // The same shop was an expense before.
        #expect(item.suggestion?.accountId == accounts.expense)
        #expect(item.possibleMatch == nil)

        #expect(Array(await phone.keys.addresses.values) == [FakeBank.address])
        let id = try #require(phone.books.open?.id)
        let kept = String(decoding: try #require(try phone.books.bank(of: id)), as: UTF8.self)
        #expect(!kept.contains("s%40fe") && !kept.contains("bridge.example.com"))

        let overview = try await tools.call(GetOverview())
        #expect(overview.bank.links == 1 && overview.bank.pending == 1)
        #expect(overview.freshness.bankUpdatedAt != nil)
        #expect(overview.freshness.waitingSince?.rawValue == "2027-06-15")
        #expect(overview.accounts.first { $0.id == accounts.bank }?.bankLinked == true)
    }

    @Test("a card and a bank account that the book did not have are made beside their kind, and linked")
    func newAccounts() async throws {
        let accounts = try await book()
        let tools = phone.tools
        let card = try await tools.call(AddBankAccount(name: "Visa: 1234", isCard: true)).accountId
        let bank = try await tools.call(AddBankAccount(name: "Savings", isCard: false)).accountId
        let twin = try await tools.call(AddBankAccount(name: "Savings", isCard: false)).accountId
        let all = try await tools.call(GetOverview()).accounts
        func one(_ id: Guid) throws -> Overview.Account { try #require(all.first { $0.id == id }) }
        #expect(try one(card).name == "Visa  1234" && one(card).type == "CREDIT")
        #expect(try all.first { $0.id == (try one(card)).parentId }?.type == "LIABILITY")
        #expect(try one(bank).parentId == one(accounts.bank).parentId && one(twin).name == "Savings 2")

        phone.bank.addAccount("visa", named: "Visa")
        phone.bank.add("t1", to: "visa", at: ago(1), "-12.50", "Corner Shop")
        let claimed = try await tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        #expect(claimed.eligibleAccounts.count == 4)
        _ = try await tools.call(CreateBankLink(
            connectionId: claimed.connectionId, simplefinAccountId: "visa", accountId: card))
        _ = try await tools.call(SyncBankLinks())
        let item = try #require(try await pending(tools).first)
        _ = try await tools.call(CommitPendingBankTransactions(items: [.import(item.id, to: accounts.expense)]))
        // Spent on a card, so more is owed.
        let after = try await tools.call(GetOverview())
        #expect(after.totals.liabilities.rawValue == "12.50")
        #expect(after.accounts.first { $0.id == accounts.expense }?.balance.rawValue == "93.00")
    }

    @Test("a confirmed one is in the book once, and never comes back")
    func imports() async throws {
        let accounts = try await book()
        let tools = phone.tools
        _ = try await linked(tools, to: accounts.bank)
        phone.bank.add("t1", to: "chk", at: ago(1), "-12.50", "Corner Shop")
        _ = try await tools.call(SyncBankLinks())
        let item = try #require(try await pending(tools).first)

        let decision = CommitPendingBankTransactions(items: [.import(item.id, to: accounts.expense)])
        let first = try await tools.call(decision)
        #expect(first.results.first?.status == .imported && first.pending == 0)
        // The reply was lost, so the app asks again.
        let again = try await tools.call(decision)
        #expect(again.results.first?.status == .alreadyDone)
        #expect(again.results.first?.transactionId == first.results.first?.transactionId)

        let bank = try await tools.call(GetAccountActivity(accountId: accounts.bank))
        #expect(bank.entries.first?.description == "Corner Shop")
        #expect(bank.balance.rawValue == "407.00")
        #expect(bank.entries.count == 3)

        // Another launch, a quarter of an hour later.
        try phone.clock.advance(by: 16 * 60)
        #expect(try await phone.tools.call(SyncBankLinks()).results.first?.new == 0)
        #expect(try await pending(phone.tools).isEmpty)
    }

    @Test("a copy of what is in the book is offered as a match, and adds nothing")
    func matches() async throws {
        let accounts = try await book()
        let tools = phone.tools
        _ = try await linked(tools, to: accounts.bank)
        phone.bank.add("t1", to: "chk", at: ago(1), "-80.50", "PAPERMILL")
        _ = try await tools.call(SyncBankLinks())
        let item = try #require(try await pending(tools).first)
        let match = try #require(item.possibleMatch)
        #expect(match.description == "Paper Mill Supplies")

        _ = try await tools.call(CommitPendingBankTransactions(items: [.match(item.id, with: match.transactionId)]))
        let bank = try await tools.call(GetAccountActivity(accountId: accounts.bank))
        #expect(bank.entries.count == 2 && bank.balance.rawValue == "419.50")

        // The next one for the same amount is another purchase.
        phone.bank.add("t2", to: "chk", at: ago(1), "-80.50", "PAPERMILL")
        try phone.clock.advance(by: 16 * 60)
        _ = try await tools.call(SyncBankLinks())
        #expect(try await pending(tools).map(\.possibleMatch) == [nil])
    }

    @Test("all decisions are recorded, or none")
    func allOrNone() async throws {
        let accounts = try await book()
        let tools = phone.tools
        _ = try await linked(tools, to: accounts.bank)
        phone.bank.add("t1", to: "chk", at: ago(1), "-1.00", "One")
        phone.bank.add("t2", to: "chk", at: ago(2), "-2.00", "Two")
        _ = try await tools.call(SyncBankLinks())
        let items = try await pending(tools)
        #expect(items.map(\.description) == ["One", "Two"])
        await #expect(throws: ToolFailure.self) {
            try await tools.call(CommitPendingBankTransactions(items: [
                .import(items[0].id, to: accounts.expense), .import(items[1].id, to: accounts.bank),
            ]))
        }
        #expect(try await pending(tools).count == 2)
        #expect(try await tools.call(GetAccountActivity(accountId: accounts.bank)).entries.count == 2)
    }

    @Test("a skipped one can be brought back")
    func skips() async throws {
        let accounts = try await book()
        let tools = phone.tools
        _ = try await linked(tools, to: accounts.bank)
        phone.bank.add("t1", to: "chk", at: ago(1), "-1.00", "One")
        _ = try await tools.call(SyncBankLinks())
        let id = try #require(try await pending(tools).first?.id)
        #expect(try await tools.call(CommitPendingBankTransactions(items: [.skip(id)])).pending == 0)
        #expect(try await tools.call(ListPendingBankTransactions(status: .skipped)).items.map(\.id) == [id])
        #expect(try await tools.call(CommitPendingBankTransactions(items: [.restore(id)])).pending == 1)
    }

    @Test("what carries the bank's id already is not offered, in a book from somewhere else")
    func alreadyTagged() async throws {
        let bank = Mutex<Guid?>(nil)
        try await phone.addBook { store, accounts in
            let account = try need(accounts, "BANK")
            bank.withLock { $0 = account }
            _ = try await store.record(
                [.add(
                    bankId: "t1", date: "2027-06-01", description: "Old", account: account,
                    other: try need(accounts, "EXPENSE"), amount: try Money(num: -100, denom: 100))],
                ids: phone.ids)
        }
        let tools = phone.tools
        _ = try await linked(tools, to: try #require(bank.withLock { $0 }))
        phone.bank.add("t1", to: "chk", at: ago(14), "-1.00", "Old")
        phone.bank.add("t2", to: "chk", at: ago(1), "-1.00", "New")
        #expect(try await tools.call(SyncBankLinks()).results.first?.new == 1)
        #expect(try await pending(tools).map(\.description) == ["New"])
    }

    @Test("two accounts at one bank are asked for once, and not again within 15 minutes")
    func oneRequest() async throws {
        let accounts = try await book()
        let tools = phone.tools
        _ = try await linked(tools, to: accounts.bank)
        let before = phone.bank.requests.count
        _ = try await tools.call(SyncBankLinks())
        // An account that is kept already needs 90 days, which is one request.
        #expect(phone.bank.requests.count == before + 1)
        #expect(try await tools.call(SyncBankLinks()).results.first?.status == .skippedRecent)
        #expect(phone.bank.requests.count == before + 1)
    }

    @Test("an empty account goes back a year, in steps the bank allows")
    func goesBack() async throws {
        let bank = Mutex<Guid?>(nil)
        try await phone.addBook { _, accounts in
            let account = try need(accounts, "BANK")
            bank.withLock { $0 = account }
        }
        let tools = phone.tools
        _ = try await linked(tools, to: try #require(bank.withLock { $0 }))
        phone.bank.setCap(45)
        for days in [10, 60, 100, 200, 360] { phone.bank.add("t\(days)", to: "chk", at: ago(days), "1.00", "\(days)") }
        phone.bank.add("old", to: "chk", at: ago(400), "1.00", "too old")
        #expect(try await tools.call(SyncBankLinks()).results.first?.new == 5)
        #expect(try await pending(tools).map(\.description) == ["10", "60", "100", "200", "360"])
    }

    @Test("no connection is said as that, and loses nothing")
    func offline() async throws {
        let accounts = try await book()
        let tools = phone.tools
        _ = try await linked(tools, to: accounts.bank)
        phone.bank.setOffline(true)
        await #expect(throws: ClientError.unreachable) { try await tools.call(SyncBankLinks()) }
        phone.bank.setOffline(false)
        #expect(try await tools.call(SyncBankLinks()).results.first?.status == .synced)
    }

    @Test("a connection that ended says what to do")
    func ended() async throws {
        let accounts = try await book()
        let tools = phone.tools
        _ = try await linked(tools, to: accounts.bank)
        phone.bank.setStatus(403)
        #expect(try await tools.call(SyncBankLinks()).results.first?.message?.contains("connect it again") == true)
        phone.bank.setStatus(402)
        #expect(try await tools.call(SyncBankLinks()).results.first?.message?.contains("payment") == true)
        // A new phone has the list, but not the key.
        phone.bank.setStatus(200)
        await phone.keys.forgetAll()
        #expect(try await tools.call(SyncBankLinks()).results.first?.status == .failed)
    }

    @Test("a token is good once, and a lost answer does not waste it")
    func token() async throws {
        let accounts = try await book()
        let tools = phone.tools
        phone.bank.addAccount("chk", named: "Everyday Checking")
        phone.bank.setOffline(true)
        let lost = await #expect(throws: ToolFailure.self) {
            try await tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        }
        #expect(lost?.code == .bankUnreachable)
        phone.bank.setOffline(false)
        let first = try await tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        #expect(try await tools.call(ClaimSimplefinToken(setupToken: FakeBank.token)).connectionId == first.connectionId)
        #expect(first.eligibleAccounts.map(\.accountId) == [accounts.bank])
        let used = await #expect(throws: ToolFailure.self) {
            try await phone.tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        }
        #expect(used?.code == .bankTokenUsed)
    }

    @Test("an address that is no real site is never called", arguments: [
        "http://bridge.example.com/claim", "https://localhost/claim", "https://192.168.1.4/claim", "nonsense",
    ])
    func unsafe(address: String) async throws {
        _ = try await book()
        let token = Data(address.utf8).base64EncodedString()
        await #expect(throws: ToolFailure.self) { try await phone.tools.call(ClaimSimplefinToken(setupToken: token)) }
        #expect(phone.bank.requests.isEmpty)
    }

    @Test("removing the bank throws away what waits, and the key")
    func removes() async throws {
        let accounts = try await book()
        let tools = phone.tools
        let link = try await linked(tools, to: accounts.bank)
        phone.bank.add("t1", to: "chk", at: ago(1), "-1.00", "One")
        _ = try await tools.call(SyncBankLinks())
        #expect(try await tools.call(DeleteBankLink(linkId: link)) == .init(deleted: true, discardedPending: 1))
        #expect(await phone.keys.addresses.isEmpty)
        #expect(try await tools.call(ListBankLinks()).links.isEmpty)
        #expect(try await tools.call(GetOverview()).bank.pending == 0)
    }
}
