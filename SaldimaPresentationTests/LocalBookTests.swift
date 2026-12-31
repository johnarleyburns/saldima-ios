// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

private struct Unknown: ToolCall {
    static let name = "unknown"
    struct Reply: Codable, Sendable {}
}

@Suite("The book on this phone")
struct LocalBookTests {
    /// Sales of 500.00 this year and 80.00 last year, 120.50 spent, 40.00 of it on a card.
    private func filled(_ phone: Phone) async throws -> (bank: Guid, card: Guid, expense: Guid) {
        let found = Mutex<(bank: Guid, card: Guid, expense: Guid)?>(nil)
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME")
            let expense = try need(accounts, "EXPENSE"), card = try #require(accounts["CREDIT"] ?? accounts["LIABILITY"] ?? accounts["PAYABLE"])
            try await phone.post(store, "2026-11-02", "Old sale", from: income, to: bank, 80_00)
            try await phone.post(store, "2027-02-01", "Sale", from: income, to: bank, 500_00)
            try await phone.post(store, "2027-03-01", "Paper", from: bank, to: expense, 80_50)
            try await phone.post(store, "2027-03-02", "Ink", from: card, to: expense, 40_00)
            found.withLock { $0 = (bank, card, expense) }
        }
        return try #require(found.withLock { $0 })
    }

    @Test("the first screen adds up, with income for this year only")
    func overview() async throws {
        let phone = Phone()
        let accounts = try await filled(phone)
        let overview = try await phone.tools.call(GetOverview())

        #expect(overview.book.name == "Alder Lane")
        #expect(overview.totals.assets.rawValue == "499.50")
        #expect(overview.totals.liabilities.rawValue == "40.00")
        #expect(overview.totals.netWorth.rawValue == "459.50")
        #expect(overview.totals.complete)
        #expect(overview.summary.income.rawValue == "500.00")
        #expect(overview.summary.expenses.rawValue == "120.50")
        #expect(overview.summary.netProfit.rawValue == "379.50")
        #expect(overview.summary.imbalance.rawValue == "0.00")
        #expect(overview.summary.incomeFrom.rawValue == "2027-01-01")
        #expect(overview.freshness.latestTransactionOn?.rawValue == "2027-03-02")

        let bank = try #require(overview.accounts.first { $0.id == accounts.bank })
        #expect(bank.balance.rawValue == "499.50")
        let parent = try #require(overview.accounts.first { $0.id == bank.parentId })
        #expect(parent.total.rawValue == "499.50")
        #expect(bank.path == "\(parent.path):\(bank.name)")
        #expect(overview.accounts.first { $0.id == accounts.card }?.creditNormal == true)
    }

    @Test("every parent comes before its children")
    func order() async throws {
        let phone = Phone()
        try await phone.addBook()
        var seen: Set<Guid> = []
        for account in try await phone.tools.call(GetOverview()).accounts {
            if let parent = account.parentId { #expect(seen.contains(parent)) }
            seen.insert(account.id)
        }
        #expect(!seen.isEmpty)
    }

    @Test("what an account has today, later, cleared, reconciled, and at the least")
    func balances() async throws {
        let phone = Phone()
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME"), expense = try need(accounts, "EXPENSE")
            try await phone.post(store, "2027-02-01", "Sale", from: income, to: bank, 500_00)
            try await phone.post(store, "2027-03-01", "Paper", from: bank, to: expense, 80_50)
            try await phone.post(store, "2027-07-01", "Rent", from: bank, to: expense, 400_00)
            try await phone.post(store, "2027-07-02", "Sale to come", from: income, to: bank, 50_00)
            for (name, state) in [("Sale", "y"), ("Paper", "c")] {
                let found = try #require(try await store.transactions().first { $0.description == name })
                let side = try #require(found.splits.first { $0.accountGuid == bank }?.guid)
                try await store.setSplitReconcileState(
                    transactionGuid: found.guid, splitGuid: side, state: state, reconcileDate: state == "y" ? "2027-02-28 10:59:00 +0000" : nil)
            }
        }
        let bank = try #require(try await phone.tools.call(GetOverview()).accounts.first { $0.type == "BANK" && !$0.placeholder }).id
        let first = try await phone.tools.call(GetAccountActivity(accountId: bank, limit: 1))
        let found = try #require(first.balances)
        #expect(found.today.rawValue == "419.50")
        #expect(found.later.rawValue == "69.50")
        #expect(found.cleared.rawValue == "419.50")
        #expect(found.reconciled.rawValue == "500.00")
        #expect(found.lowest.rawValue == "19.50")
        #expect(try await phone.tools.call(GetAccountActivity(accountId: bank, limit: 1, cursor: first.nextCursor)).balances == nil)
    }

    @Test("an account lists newest first, page by page, with the balance after each")
    func activity() async throws {
        let phone = Phone()
        let bank = try await filled(phone).bank
        let tools = phone.tools
        let first = try await tools.call(GetAccountActivity(accountId: bank, limit: 2))
        #expect(first.balance.rawValue == "499.50")
        #expect(first.entries.map(\.description) == ["Paper", "Sale"])
        #expect(first.entries.map(\.amount.rawValue) == ["-80.50", "500.00"])
        #expect(first.entries.map(\.runningBalance.rawValue) == ["499.50", "580.00"])
        #expect(first.entries.first?.counterAccount?.name.isEmpty == false)

        let second = try await tools.call(GetAccountActivity(accountId: bank, limit: 2, cursor: first.nextCursor))
        #expect(second.entries.map(\.description) == ["Old sale"])
        #expect(second.entries.map(\.runningBalance.rawValue) == ["80.00"])
        #expect(second.nextCursor == nil)
    }

    @Test("a transaction shows both sides")
    func transaction() async throws {
        let phone = Phone()
        let bank = try await filled(phone).bank
        let tools = phone.tools
        let entry = try #require(try await tools.call(GetAccountActivity(accountId: bank)).entries.first)
        let whole = try await tools.call(GetTransaction(transactionId: entry.transactionId)).transaction
        #expect(whole.description == "Paper")
        #expect(Set(whole.splits.map(\.amount.rawValue)) == ["80.50", "-80.50"])
        #expect(whole.splits.allSatisfy { $0.accountPath.contains(":") })
    }

    private func receipt(_ key: String, _ accounts: (bank: Guid, card: Guid, expense: Guid), dryRun: Bool? = nil) throws
        -> CreateReceipt {
        CreateReceipt(
            idempotencyKey: key, image: dryRun == true ? nil : ReceiptImage(Data([0xFF, 0xD8, 0xFF, 1]), mimeType: .jpeg),
            date: try #require(Day("2027-03-02")), description: "Corner Shop", amount: try #require(Amount("40.00")),
            expenseAccountId: accounts.expense, paymentAccountId: accounts.card, dryRun: dryRun)
    }

    @Test("a receipt is posted once, however often it is sent, and is still there tomorrow")
    func createsReceipt() async throws {
        let phone = Phone()
        let accounts = try await filled(phone)
        let key = phone.ids.guid().rawValue
        let first = try await phone.tools.call(receipt(key, accounts))
        // Another launch: nothing is remembered but the files.
        let tools = phone.tools
        let again = try await tools.call(receipt(key, accounts))
        #expect(first.transactionId != nil && again.transactionId == first.transactionId)

        let card = try await tools.call(GetAccountActivity(accountId: accounts.card))
        #expect(card.entries.count == 2)
        #expect(card.balance.rawValue == "-80.00")
        let photo = try await tools.callWithImages(GetReceipt(transactionId: try #require(first.transactionId)))
        #expect(photo.images.first?.data == Data([0xFF, 0xD8, 0xFF, 1]))
        #expect(try await tools.call(SearchTransactions(hasDocLink: true)).transactions.map(\.guid) == [first.transactionId])
    }

    @Test("a purchase that is already there is offered, not posted twice")
    func matches() async throws {
        let phone = Phone()
        let accounts = try await filled(phone)
        let tools = phone.tools
        let found = try await tools.call(receipt("k", accounts, dryRun: true))
        #expect(found.possibleMatches.map(\.description) == ["Ink"])
        let ink = try #require(found.possibleMatches.first?.transactionId)
        let photo = ReceiptImage(Data([0xFF, 0xD8, 0xFF, 2]), mimeType: .jpeg)
        _ = try await tools.call(AttachReceipt(idempotencyKey: phone.ids.guid().rawValue, transactionId: ink, image: photo))
        #expect(try await tools.call(receipt("k", accounts, dryRun: true)).possibleMatches.first?.hasReceipt == true)
        await #expect(throws: ToolFailure.self) {
            try await tools.call(AttachReceipt(idempotencyKey: phone.ids.guid().rawValue, transactionId: ink, image: photo))
        }
    }

    @Test("a photo that stayed behind is said to be missing")
    func missingPhoto() async throws {
        let phone = Phone()
        try await phone.addBook { store, accounts in
            try await phone.post(
                store, "2027-03-01", "Paper", from: try need(accounts, "BANK"), to: try need(accounts, "EXPENSE"), 1_00,
                link: "receipts/0f8fad5b-d9cb-469f-a165-70867728950e.jpg")
        }
        let tools = phone.tools
        let id = try #require(try await tools.call(SearchTransactions(hasDocLink: true)).transactions.first?.guid)
        let failure = await #expect(throws: ToolFailure.self) { try await tools.call(GetReceipt(transactionId: id)) }
        #expect(failure?.message == "The photo of this receipt is not on this iPhone.")
    }

    @Test("two books stay apart, and the last one opened stays open")
    func twoBooks() async throws {
        let phone = Phone()
        try await phone.addBook(named: "First.gnucash")
        try phone.clock.advance(by: 60)
        let second = try await phone.addBook(named: "Second.gnucash")
        let tools = phone.tools
        #expect(try await tools.call(GetOverview()).book.name == "Second")
        let first = try #require(phone.books.all.first)
        _ = try await tools.call(SwitchBook(bookId: first.id))
        #expect(try await tools.call(GetOverview()).book.name == "First")
        #expect(try await phone.tools.call(ListBooks()).books.map(\.active) == [true, false])
        try phone.books.remove(first.id)
        #expect(phone.books.open?.id == second.id)
    }

    @Test("a file that is no book is turned away and leaves nothing", arguments: ["hello", "<?xml version=\"1.0\"?><a/>", ""])
    func notABook(text: String) async throws {
        let phone = Phone()
        await #expect(throws: PhoneBooks.Failure.notABook) {
            try await phone.books.add(Data(text.utf8), named: "x.gnucash", clock: phone.clock, ids: phone.ids)
        }
        #expect(phone.books.all.isEmpty)
        #expect(phone.books.open == nil)
    }

    @Test("a file with euros or shares says that the total leaves them out")
    func foreign() async throws {
        let phone = Phone()
        let url = phone.root.appendingPathComponent("made.gnucash")
        try await phone.addBook(named: "made.gnucash") { store, accounts in
            try await phone.post(
                store, "2027-03-01", "Move", from: try need(accounts, "INCOME"), to: try need(accounts, "BANK"), 10_00)
        }
        let bank = try #require(try await phone.tools.call(GetOverview()).accounts.first { $0.balance.rawValue == "10.00" && $0.type == "BANK" })
        let data = try Data(contentsOf: url)
        let text = try #require(BookText.xml(of: data))
        // The same book, with that one account kept in euros.
        let node = try #require(text.range(of: "<act:id type=\"guid\">\(bank.id)</act:id>"))
        let changed = text.replacingCharacters(
            in: node,
            with: text[node] + "<act:commodity><cmdty:space>CURRENCY</cmdty:space><cmdty:id>EUR</cmdty:id></act:commodity>")
        try phone.clock.advance(by: 60)
        _ = try await phone.books.add(Data(changed.utf8), named: "euro.gnucash", clock: phone.clock, ids: phone.ids)

        let overview = try await phone.tools.call(GetOverview())
        #expect(overview.totals.complete == false)
        #expect(overview.totals.assets.rawValue == "0.00")
        #expect(overview.accounts.first { $0.id == bank.id }?.currency == "EUR")
        #expect(overview.accounts.first { $0.id == bank.id }?.balance.rawValue == "10.00")
    }

    @Test("other currencies and shares count on the front page and in its statements")
    func currencies() async throws {
        let phone = Phone(), url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        let overview = try await phone.tools.call(GetOverview())
        // There is no price for the pounds. The rest is what GnuCash says at the end of 2026, after the last price.
        #expect(overview.totals.assets.rawValue == "25112.33" && overview.totals.liabilities.rawValue == "53.89" && overview.totals.netWorth.rawValue == "25058.44")
        #expect(!overview.totals.complete && overview.summary.equity.rawValue == "20000.00" && overview.summary.income.rawValue == "0.00")
        func account(_ name: String) -> Overview.Account? { overview.accounts.first { $0.name == name } }
        #expect(account("Euro bank")?.balance.rawValue == "2050.50" && account("Broker")?.total.rawValue == "2728.06" && account("Assets")?.total.rawValue == "25112.33")

        let sheet = try await phone.tools.call(GetStatement(to: try #require(Day("2026-12-31"))))
        #expect(sheet.gains?.rawValue == "581.44" && sheet.earnings?.rawValue == "4477.00" && sheet.otherSide?.rawValue == "25112.33" && !sheet.complete)
        #expect(sheet.sections[0].lines.first { $0.name == "Acme" }?.balance.rawValue == "2228.06")
        let income = try await phone.tools.call(GetStatement(from: Day("2026-01-01"), to: try #require(Day("2026-12-31"))))
        #expect(income.gains == nil && income.net.rawValue == "4477.00" && income.complete)
        #expect(await MainActor.run { StatementModel(.balanceSheet, tools: phone.tools, clock: phone.clock, when: phone.when) }.gains() == "Unrealized gains")
    }

    @Test("what is not on the phone yet is refused, not made up")
    func notYet() async throws {
        let phone = Phone()
        try await phone.addBook()
        let tools = phone.tools
        #expect(try await tools.call(ListBankLinks()).links.isEmpty)
        await #expect(throws: ClientError.notOffered) { try await tools.call(Unknown()) }
    }

    @Test("a copy to keep holds the book and its photos")
    func archive() async throws {
        let phone = Phone()
        let accounts = try await filled(phone)
        _ = try await phone.tools.call(receipt(phone.ids.guid().rawValue, accounts))
        let id = try #require(phone.books.open?.id)
        let zip = try phone.books.archive(id, clock: phone.clock)
        #expect(zip.range(of: Data("book.gnucash".utf8)) != nil)
        #expect(zip.range(of: Data("receipts/".utf8)) != nil)
        #expect(zip.range(of: try Data(contentsOf: phone.books.file(of: id))) != nil)
    }

    @Test("a copy to keep holds every receipt and every statement, whole")
    func archiveHoldsEverything() async throws {
        let phone = Phone()
        let accounts = try await filled(phone)
        for _ in 1...3 { _ = try await phone.tools.call(receipt(phone.ids.guid().rawValue, accounts)) }
        let id = try #require(phone.books.open?.id)
        let folder = try phone.books.file(of: id).deletingLastPathComponent()
        let statements = folder.appendingPathComponent("statements", isDirectory: true)
        try FileManager.default.createDirectory(at: statements, withIntermediateDirectories: true)
        try Data("June, as the bank sent it".utf8).write(to: statements.appendingPathComponent("june.pdf"))

        let zip = try phone.books.archive(id, clock: phone.clock)

        let receipts = try FileManager.default.contentsOfDirectory(
            atPath: folder.appendingPathComponent("receipts").path)
        #expect(receipts.count == 3)
        for name in receipts { #expect(zip.range(of: Data("receipts/\(name)".utf8)) != nil) }
        #expect(zip.range(of: Data("statements/june.pdf".utf8)) != nil)
        #expect(zip.range(of: Data("June, as the bank sent it".utf8)) != nil)
    }
}

extension StatementModel {
    fileprivate func gains() async -> String? {
        await load()
        return sections.last?.gains?.name
    }
}
