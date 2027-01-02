// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("Files with several accounts, and tables that nobody knows")
struct LedgerImportTests {
    private let phone = Phone()

    private func open() async throws -> (model: ImportModel, tools: LocalBook, overview: OverviewModel) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/ledger-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Ledger.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools, cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        return (ImportModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when) { await overview.refreshAfterChange() }, tools, overview)
    }

    @Test("one register of Quicken goes to the account that somebody chooses, and is there once")
    func register() async throws {
        let (model, tools, overview) = try await open()
        let text = "!Type:Bank\nD1/15/27\nT-90.00\nPCorner Market\nSFood:Snacks\n$-60.00\nSRent\n$-30.00\n^\nD1/16/27\nT-12.00\nPCinema\nLFun\n^\n"
        await model.read([("Register.qif", Data(text.utf8))])
        #expect(model.hasLedger && !model.hasStatement && model.files.first?.isUsable == true && model.files.first?.summary.hasPrefix("2 transactions") == true)
        let owner = try #require(model.places.first { $0.kind == .account })
        #expect(owner.target == nil && model.title(of: owner) == "Register.qif" && !model.canAdd)
        #expect(model.places.first { $0.id == "Rent" }?.target?.accountId != nil && model.places.first { $0.id == "Fun" }?.target == .init(accountId: nil))
        let bank = try #require(model.choices(for: owner).first { $0.name == "Bank" })
        await model.choose(.init(accountId: bank.id), for: owner)
        #expect(model.canAdd && model.ledgerCounts.new == 2)
        await model.add()
        #expect(model.problem == nil && model.outcome == "Added: 2.")
        let found = try await tools.call(SearchTransactions(query: "corner market", limit: 10)).transactions
        #expect(found.count == 1 && found[0].splits.count == 3 && found[0].splits.contains { $0.accountPath.hasSuffix("Food:Snacks") && $0.amount.rawValue == "60.00" })
        #expect(overview.overview?.accounts.contains { $0.name == "Fun" && $0.type == "EXPENSE" } == true)
        await model.read([("Register.qif", Data(text.utf8))])
        await model.choose(.init(accountId: bank.id), for: owner)
        #expect(!model.canAdd && model.ledgerCounts == (0, 2))
    }

    @Test("a table with headings that nobody knows can be read once somebody says what they are")
    func columns() async throws {
        let (model, _, _) = try await open()
        let text = "Wann,Wer,Raus,Rein\n2027-01-15,Corner Market,90.00,\n2027-01-16,Acme,,500.00\n"
        await model.read([("a.csv", Data(text.utf8))])
        #expect(model.needsColumns && model.files.first?.isUsable == false)
        #expect(model.columnTitles == ["Wann \u{00B7} 2027-01-16", "Wer \u{00B7} Acme", "Raus \u{00B7} 90.00", "Rein \u{00B7} 500.00"], "\(model.columnTitles)")
        await model.choose(columns: .init(dateIndex: 0, descriptionIndex: 1, valueIndex: nil, outflowIndex: 2, inflowIndex: 3, categoryIndex: nil, referenceIndex: nil))
        #expect(!model.needsColumns && model.files.first?.summary.hasPrefix("2 transactions") == true && model.totals?.moneyIn == "$500.00" && model.totals?.moneyOut == "$90.00")
        // One that is known can be corrected, too.
        await model.read([("b.csv", Data("Date,Amount,Description,Note\n2027-01-15,-5.00,x,Ferry\n".utf8))])
        #expect(!model.needsColumns && model.columnMap?.descriptionIndex == 2)
    }
}
