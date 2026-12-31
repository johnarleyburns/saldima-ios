// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// It is June 16, 2027, and the entries of this book are from 2026.
@MainActor
@Suite("Old entries are locked")
struct BookRulesModelTests {
    @Test("what is long ago is only to be read, and nothing new goes there")
    func locks() async throws {
        let phone = Phone(), url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        var changes = 0
        let model = BookRulesModel(tools: tools) { changes += 1 }
        await model.load()
        #expect(model.isKnown && !model.isLocking && !model.numbersSides)
        let old = try #require(try await tools.call(SearchTransactions(query: "Salary")).transactions.first?.guid)
        #expect(try await tools.call(GetTransaction(transactionId: old)).transaction.isLocked == false)
        await model.setLockDays(BookRulesModel.usualDays)
        #expect(model.isLocking && changes == 1 && model.problem == nil)
        #expect(try await tools.call(GetTransaction(transactionId: old)).transaction.isLocked == true)
        await #expect(throws: ToolFailure.self) { try await tools.call(DeleteEntry(transactionId: old)) }

        let accounts = try await tools.call(GetOverview()).accounts
        let bank = try #require(accounts.first { $0.name == "Bank" }?.id), food = try #require(accounts.first { $0.name == "Food" }?.id)
        func entry(_ day: String) throws -> CreateEntry {
            CreateEntry(
                id: phone.ids.guid(), date: try #require(Day(day)), description: "Lunch", number: "", notes: "",
                sides: [.init(accountId: food, amount: try #require(Amount("5.00"))), .init(accountId: bank, amount: try #require(Amount("-5.00")))])
        }
        await #expect(throws: ToolFailure.self) { try await tools.call(try entry("2027-03-17")) }
        _ = try await tools.call(try entry("2027-03-18"))
        await model.setLockDays(0)
        _ = try await tools.call(try entry("2027-03-17"))
        // An entry can point to a page on the web, and to nothing else.
        _ = try await tools.call(SetLink(transactionId: old, link: "example.com/bill"))
        #expect(try await tools.call(GetTransaction(transactionId: old)).transaction.docLink == "https://example.com/bill")
        await #expect(throws: ToolFailure.self) { try await tools.call(SetLink(transactionId: old, link: "file:///etc/hosts")) }
        _ = try await tools.call(SetLink(transactionId: old, link: " "))
        #expect(try await tools.call(GetTransaction(transactionId: old)).transaction.docLink?.isEmpty != false)
        await model.setNumbersSides(true)
        let again = BookRulesModel(tools: tools) {}
        await again.load()
        #expect(again.numbersSides && !again.isLocking)
    }
}
