// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On a book with numbers, notes, memos and one voided entry. It is June 16, 2027.
@MainActor
@Suite("Finding things")
struct FindTests {
    private let phone = Phone()

    private func open(_ book: String = "ledger-desktop") async throws -> FindModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/\(book).gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Ledger.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let saved = SavedReportsModel(tools: tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        return FindModel(tools: tools, overview: overview, saved: saved, clock: phone.clock, when: phone.when)
    }

    private func titles(_ model: FindModel, _ words: String = "") async -> [String] {
        model.words = words
        await model.find()
        return model.rows.map(\.header.title)
    }

    @Test("a description, number, note, memo or amount finds an entry, and every word has to fit")
    func words() async throws {
        let model = try await open()
        #expect(await titles(model, "zoe") == ["Sale to Zoe", "Sale to Zoe"])
        #expect(model.rows.map(\.header.date.rawValue) == ["2027-01-03", "2026-12-27"])
        #expect(await titles(model, "AUNT") == ["Loan"])
        #expect(await titles(model, "drawer") == ["Sale, some in cash"])
        #expect(await titles(model, "105") == ["Rent"])
        #expect(await titles(model, "120.50") == ["Bob", "Sale to Bob"])
        #expect(await titles(model, "sale 120.5") == ["Sale to Bob"])
        #expect(await titles(model, "sale aunt").isEmpty)
        #expect(await titles(model, "Ann").count == 2)
        #expect(await titles(model, " ").isEmpty && !model.foundNothing)
        #expect(await titles(model, "nobody at all").isEmpty && model.foundNothing)
    }

    @Test("the filter works alone and with words, and its parts are about the same side")
    func filter() async throws {
        let model = try await open(), bank = try #require(model.accounts.first { $0.name == "Bank" }?.id)
        (model.filter.from, model.filter.to) = (phone.when.date(of: try #require(Day("2026-02-02"))), phone.when.date(of: try #require(Day("2026-02-14"))))
        #expect(Set(await titles(model)) == ["Rent", "Bob", "Card", "Sale, some in cash"])
        #expect(await titles(model, "rent") == ["Rent"])
        // Features and reports have no dates.
        #expect(model.reports.isEmpty && model.features.isEmpty)
        model.filter = .init()
        (model.filter.least, model.filter.most) = ("1,000", "")
        #expect(await titles(model) == ["Loan", "Start"])
        model.filter = .init()
        (model.filter.account, model.filter.state) = (bank, .cleared)
        #expect(Set(await titles(model)) == ["Rent", "Bob", "Card"])
        model.filter.state = .voided
        #expect(await titles(model) == ["Sale to Ann"] && model.rows[0].header.isVoided)
        // $50.00 went to Paper; what left the bank was $30.00 and $20.00.
        model.filter = .init()
        (model.filter.account, model.filter.least, model.filter.most) = (bank, "50", "50")
        #expect(await titles(model).isEmpty)
    }

    @Test("something that was just entered is found")
    func fresh() async throws {
        let model = try await open()
        #expect(await titles(model, "gazebo").isEmpty)
        let store = try BookStore(url: phone.books.file(of: try #require(phone.books.open).id)), accounts = model.accounts
        let bank = try #require(accounts.first { $0.name == "Bank" }?.id), paper = try #require(accounts.first { $0.name == "Paper" }?.id)
        try await phone.post(store, "2027-02-01", "Caf\u{E9} gazebo", from: bank, to: paper, 1234)
        let found = try await store.find(Finding(words: "cafe gazebo"), limit: 5)
        #expect(found.map(\.transaction.description) == ["Caf\u{E9} gazebo"])
        try await store.deleteTransaction(found[0].transaction.guid)
        #expect(try await store.find(Finding(words: "gazebo"), limit: 5).isEmpty)
        await store.close()
    }

    @Test("features, reports and accounts come at once, also by GnuCash's words for them")
    func features() async throws {
        let model = try await open()
        model.words = "cheque"
        #expect(model.features == [.checks])
        model.words = "tax table"
        #expect(model.features == [.salesTaxes])
        model.words = "trial"
        #expect(model.reports == [.trialBalance])
        model.words = "bank"
        #expect(model.features.contains(.banks) && model.foundAccounts.map(\.name) == ["Bank"])
    }

    @Test("what makes up a statement's balance is ticked when there is one answer only")
    func ticks() async throws {
        let find = try await open(), bank = try #require(find.accounts.first { $0.name == "Bank" })
        let model = ReconcileModel(bank, tools: phone.tools, clock: phone.clock, when: phone.when)
        await model.load()
        #expect(model.starting == "$1,851.17" && !model.canSearch)
        model.ending = "2043.18"
        #expect(model.canSearch && model.difference == "$897.50")
        await model.searchTicks()
        #expect(model.isBalanced && model.problem == nil)
        #expect(Set(model.rows.filter(\.isTicked).map(\.amount)) == ["\u{2212}$800.00", "$120.50", "\u{2212}$25.99", "$1,000.00", "\u{2212}$102.50"])

        // The rent of March is as good as that of April.
        let other = ReconcileModel(bank, tools: phone.tools, clock: phone.clock, when: phone.when)
        await other.load()
        other.ending = "325.68"
        await other.searchTicks()
        #expect(!other.isBalanced && other.problem?.hasPrefix("More than one combination") == true)
        other.ending = "1145.69"
        await other.searchTicks()
        #expect(other.problem == "No combination of these entries adds up to that balance.")
    }

    @Test("the help is found with everything else, and not when entries are filtered")
    func help() async throws {
        let first = try await open()
        #expect(await titles(first, "payroll").isEmpty && first.foundNothing)
        let model = FindModel(tools: phone.tools, overview: OverviewModel(tools: phone.tools, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)), clock: phone.clock, when: phone.when),
                              saved: SavedReportsModel(tools: phone.tools, clock: phone.clock, ids: phone.ids, when: phone.when), help: HelpBook(try HelpTests.text("en")), clock: phone.clock, when: phone.when)
        model.words = "payroll"
        await model.find()
        #expect(model.helpPages.first?.id == "payroll" && model.helpPages.count <= 5 && !model.foundNothing)
        model.filter.least = "5"
        #expect(model.helpPages.isEmpty)
    }

    @Test("More lists every feature, and each only once")
    func more() {
        let listed = Feature.groups.flatMap(\.features)
        #expect(Set(listed) == Set(Feature.allCases) && listed.count == Feature.allCases.count)
        #expect(Set(listed.map(\.title)).count == listed.count)
    }
}
