// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Files with more in them than a statement, an account's page that is filtered, and what Find knows of a business.
@MainActor
@Suite("Files of other programs, and an account's own page")
struct EntryImportModelTests {
    private let phone: Phone, tools: LocalBook

    init() {
        phone = Phone()
        tools = phone.tools
    }

    private func overview() async -> OverviewModel {
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        return overview
    }

    private func importing(_ overview: OverviewModel, _ name: String, _ text: String) async -> ImportModel {
        let model = ImportModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        await model.read([(name: name, data: Data(text.utf8))])
        return model
    }

    @Test("shares are refused as a statement, and come in as entries")
    func shares() async throws {
        try await phone.addBook()
        let overview = await overview(), text = "!Account\nNBroker\nTInvst\n^\n!Type:Invst\nD1/15/2027\nNBuy\nYAcme\nI100.00\nQ10\nT1005.00\nO5.00\n^\n"
        let model = await importing(overview, "broker.qif", text)
        #expect(model.files.allSatisfy { !$0.isUsable } && !model.canAdd && model.hasEntries && !model.needsColumns)

        let entries = try #require(await model.entryImport())
        #expect(entries.usable == 1 && entries.rows.first?.title == "2027-01-15  Buy Acme" && entries.isForEntries)
        #expect(entries.places.map(\.title) == ["Broker", "Broker:Acme", "Commissions"])
        #expect(entries.places.first?.goes == "New account: Assets:Broker")
        let bank = try #require(overview.overview?.accounts.first { $0.type == "BANK" })
        await entries.put("Broker", in: bank.id)
        #expect(entries.places.first { $0.title == "Broker" }?.goes == bank.path)
        await entries.add()
        #expect(entries.outcome == "Added: 1" && entries.problem == nil)
        await overview.refreshAfterChange()
        #expect(overview.account(bank.id)?.balance.rawValue == "-1005.00")
    }

    @Test("columns that the app does not understand are chosen by hand")
    func columns() async throws {
        try await phone.addBook()
        let overview = await overview(), model = await importing(overview, "odd.csv", "When,Who,Out,In\n2027-01-15,Mart,100.00,\n2027-01-16,Work,,40.00\n")
        #expect(model.needsColumns && !model.canAdd && model.columnNames == ["When: 2027-01-15", "Who: Mart", "Out: 100.00", "In"])
        var columns = model.columns
        (columns.date, columns.text) = (0, 1)
        await model.setColumns(columns)
        #expect(model.needsColumns)
        (columns.moneyOut, columns.moneyIn) = (2, 3)
        await model.setColumns(columns)
        #expect(!model.needsColumns && model.totals?.moneyIn == "$40.00" && model.totals?.moneyOut == "$100.00" && !model.columnNames.isEmpty)
    }

    @Test("an account in another order, filtered, and with those inside it")
    func account() async throws {
        try await phone.addBook { store, accounts in
            let bank = try #require(accounts["BANK"]), expense = try #require(accounts["EXPENSE"]), income = try #require(accounts["INCOME"])
            let inside = try await store.createAccount(.init(name: "Petty", type: .bank, parentGuid: bank), ids: phone.ids)
            try await phone.post(store, "2027-05-03", "Sale", from: income, to: bank, 500_00)
            try await phone.post(store, "2027-05-10", "Paper Mill", from: bank, to: expense, 80_50)
            try await phone.post(store, "2027-06-02", "Ink", from: bank, to: expense, 20_00)
            try await phone.post(store, "2027-06-03", "Stamps", from: inside, to: expense, 5_00)
        }
        let overview = await overview(), bank = try #require(overview.overview?.accounts.first { $0.type == "BANK" && $0.total != $0.balance })
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let model = ActivityModel(account: bank, tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        func titles() -> [String] { model.days.flatMap(\.rows).map(\.title) }
        func choose(_ change: (inout GetAccountActivity.Choices) -> Void) async {
            var choices = model.choices
            change(&choices)
            await model.choose(choices)
        }
        await model.load()
        #expect(titles() == ["Ink", "Paper Mill", "Sale"] && !model.isFiltered)
        await choose { $0.order = .oldest }
        #expect(titles() == ["Sale", "Paper Mill", "Ink"])
        await choose { $0.order = .largest }
        #expect(titles() == ["Sale", "Paper Mill", "Ink"])
        await choose { $0.order = .description }
        // Each keeps the balance after it.
        #expect(titles() == ["Ink", "Paper Mill", "Sale"] && model.days.flatMap(\.rows).map(\.entry.runningBalance.rawValue) == ["399.50", "419.50", "500.00"])
        await choose { ($0.order, $0.inside) = (.newest, true) }
        #expect(titles() == ["Stamps", "Ink", "Paper Mill", "Sale"] && model.activity?.balance.rawValue == "394.50" && model.days.first?.rows.first?.entry.inside == "Petty")
        var filter = FindModel.Filter()
        (filter.least, filter.most) = ("10", "90")
        await model.set(filter, words: "")
        #expect(titles() == ["Ink", "Paper Mill"] && model.isFiltered && model.filter.least == "10.00")
        await model.set(filter, words: "mill")
        #expect(titles() == ["Paper Mill"])
        await model.set(.init(), words: "")
        #expect(titles().count == 4 && !model.isFiltered)
    }

    private func add(_ book: String) async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/\(book).gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Shop.gnucash", clock: phone.clock, ids: phone.ids)
    }

    @Test("a customer, a vendor and an invoice are found by name, number and what is on them")
    func business() async throws {
        try await add("everything-desktop")
        let overview = await overview(), business = BusinessModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when)
        let model = FindModel(tools: tools, overview: overview, saved: SavedReportsModel(tools: tools, clock: phone.clock, ids: phone.ids, when: phone.when), business: business, clock: phone.clock, when: phone.when)
        await business.load()
        func find(_ words: String) async {
            model.words = words
            await model.find()
        }
        await find("client")
        #expect(model.foundPartners.map(\.title) == ["Client & Co"] && model.foundPartners.first?.kind == .invoice && !model.foundNothing)
        #expect(model.foundDocuments.map(\.title).contains { $0.contains("1001") })
        await find("paper house")
        #expect(model.foundPartners.map(\.kind) == [.bill])
        // The job's own name finds the customer, and a line finds the invoice.
        await find("new roof")
        #expect(model.foundPartners.map(\.title) == ["Client & Co"])
        await find("nobody at all")
        #expect(model.foundPartners.isEmpty && model.foundDocuments.isEmpty && model.foundNothing)
    }

    @Test("the whole book goes out as an SQLite file, which is the same book when it comes back")
    func database() async throws {
        try await add("everything-desktop")
        let model = ListExportModel(tools: tools, bookName: "Shop", clock: phone.clock, when: phone.when)
        #expect(model.what == .accounts && ListExportModel.What.allCases.count == 5)
        model.what = .database
        #expect(model.what == .database && !model.takesDays)
        await model.make()
        let file = try #require(model.file)
        #expect(file.name == "Shop.sqlite.gnucash" && file.isBook && file.data.starts(with: Data("SQLite format 3".utf8)))
        let before = try await tools.call(ListBusiness(kind: .invoice)).documents.count
        _ = try await phone.books.add(file.data, named: file.name, clock: phone.clock, ids: phone.ids)
        #expect(try await phone.tools.call(ListBusiness(kind: .invoice)).documents.count == before && before > 0)
        model.what = .bareAccounts
        #expect(model.list == nil && !model.isDatabase && model.what == .bareAccounts)
        model.what = .entries
        #expect(model.list == .entries && model.what == .entries)
    }
}
