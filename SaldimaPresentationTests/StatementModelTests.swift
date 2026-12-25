// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// On a real book in a real file. It is June 16, 2027.
@MainActor
@Suite("Balance sheet and income statement")
struct StatementModelTests {
    private let phone = Phone()

    /// 80 earned last year and 500 this year; 80.50 paid from the bank and 40 on
    /// a card; 1,000 put in by the owner; and rent that is only due in July.
    private func open() async throws {
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME")
            let expense = try need(accounts, "EXPENSE"), equity = try need(accounts, "EQUITY")
            let card = try #require(accounts["CREDIT"] ?? accounts["LIABILITY"])
            try await phone.post(store, "2026-01-02", "Start", from: equity, to: bank, 1000_00)
            try await phone.post(store, "2026-11-02", "Old sale", from: income, to: bank, 80_00)
            try await phone.post(store, "2027-02-01", "Sale", from: income, to: bank, 500_00)
            try await phone.post(store, "2027-05-31", "Paper", from: bank, to: expense, 80_50)
            try await phone.post(store, "2027-06-01", "Ink", from: card, to: expense, 40_00)
            try await phone.post(store, "2027-07-01", "Rent", from: bank, to: expense, 300_00)
        }
    }

    private func model(_ kind: StatementModel.Kind) -> StatementModel {
        StatementModel(kind, tools: phone.tools, clock: phone.clock, when: phone.when)
    }

    private func totals(_ model: StatementModel) -> [String] {
        model.sections.map(\.total.spoken) + model.results.map(\.spoken)
    }

    @Test("a balance sheet balances, with the earnings in equity")
    func balances() async throws {
        try await open()
        let model = model(.balanceSheet)
        #expect(!model.isKnown && model.title == "Balance sheet" && model.covers == "Jun 16, 2027")
        await model.load()
        #expect(totals(model) == [
            "Total assets, $1,499.50", "Total liabilities, $40.00", "Total equity, $1,459.50",
            "Liabilities and equity, $1,499.50", "Net worth, $1,459.50",
        ])
        #expect(model.sections.map(\.earnings?.spoken) == [nil, nil, "Retained earnings, $459.50"])
        #expect(model.caveat == nil)
    }

    @Test("of an earlier day, it knows nothing of what came later")
    func earlier() async throws {
        try await open()
        let model = model(.balanceSheet)
        model.choose(.lastYear)
        #expect(model.covers == "Dec 31, 2026" && model.name(of: model.period) == "End of last year")
        await model.load()
        #expect(totals(model).first == "Total assets, $1,080.00")
        model.choose(.custom)
        model.pickedTo = try #require(phone.when.date(of: Day("2027-05-31")!))
        await model.load()
        #expect(totals(model).last == "Net worth, $1,499.50")
    }

    @Test("an income statement covers the days that were asked for, first and last included")
    func income() async throws {
        try await open()
        let model = model(.income)
        #expect(model.covers == "Jan 1, 2027 to Jun 16, 2027")
        await model.load()
        #expect(totals(model) == ["Total income, $500.00", "Total expenses, $120.50", "Net profit, $379.50"])
        model.choose(.lastMonth)
        await model.load()
        #expect(totals(model) == ["Total income, $0.00", "Total expenses, $80.50", "Net profit, minus $80.50"])
        model.choose(.lastYear)
        await model.load()
        #expect(totals(model).last == "Net profit, $80.00")
        // Other dates start from what is on the screen, and never run backwards.
        model.choose(.custom)
        #expect(model.covers == "Jan 1, 2026 to Dec 31, 2026")
        model.pickedFrom = try #require(phone.when.date(of: Day("2027-06-01")!))
        #expect(model.covers == "Jun 1, 2027 to Jun 1, 2027")
        await model.load()
        #expect(totals(model).last == "Net profit, minus $40.00")
    }

    @Test("lists only accounts with something in them, and opens and closes them")
    func rows() async throws {
        try await open()
        let model = model(.balanceSheet)
        await model.load()
        let assets = try #require(model.sections.first)
        #expect(assets.rows.contains { $0.amount == "$1,499.50" })
        #expect(assets.rows.allSatisfy { $0.amount != "$0.00" })
        model.turnAll(open: false)
        #expect(model.sections.allSatisfy { $0.rows.allSatisfy { $0.depth == 0 } })
        model.turnAll(open: true)
        #expect(model.sections.allSatisfy { $0.rows.allSatisfy { $0.branch != .closed } })
        #expect((model.sections.first?.rows.count ?? 0) > 1)
    }

    @Test("the front page says the same, and leaves out what is only due later")
    func frontPage() async throws {
        try await open()
        let overview = try await phone.tools.call(GetOverview())
        #expect(overview.totals.assets.rawValue == "1499.50" && overview.totals.netWorth.rawValue == "1459.50")
        #expect(overview.summary.assets.rawValue == "1499.50")
        // The account itself lists the rent, as GnuCash does.
        #expect(overview.accounts.contains { $0.balance.rawValue == "1199.50" })
    }

    @Test("a year that was closed still shows its income, and is not counted twice")
    func closed() async throws {
        try await open()
        let file = try phone.books.file(of: try #require(phone.books.open).id)
        let store = try BookStore(url: file)
        let sale = try #require(try await store.transactions().first { $0.description == "Old sale" })
        let start = try #require(try await store.transactions().first { $0.description == "Start" })
        let income = try #require(sale.splits.first { $0.value.num < 0 }?.accountGuid)
        let equity = try #require(start.splits.first { $0.value.num < 0 }?.accountGuid)
        try await phone.post(store, "2026-12-31", "Closing", from: equity, to: income, 80_00)
        await store.close()
        let xml = try #require(BookText.xml(of: Data(contentsOf: file)))
        let parts = xml.components(separatedBy: "<trn:description>Closing</trn:description>")
        #expect(parts.count == 2)
        let slot = "<slot><slot:key>book_closing</slot:key><slot:value type=\"integer\">1</slot:value></slot>"
        let marked = parts[0] + "<trn:description>Closing</trn:description>"
            + parts[1].replacing("<trn:slots>", with: "<trn:slots>\(slot)", maxReplacements: 1)
        _ = try await phone.books.add(Data(marked.utf8), named: "Closed.gnucash", clock: phone.clock, ids: phone.ids)

        let year = model(.income)
        year.choose(.lastYear)
        await year.load()
        #expect(totals(year).last == "Net profit, $80.00")
        let sheet = model(.balanceSheet)
        await sheet.load()
        #expect(totals(sheet).suffix(2) == ["Liabilities and equity, $1,499.50", "Net worth, $1,459.50"])
        #expect(sheet.sections.last?.earnings?.amount == "$379.50")
    }

    @Test("a failure is shown, and can be tried again")
    func fails() async throws {
        let tools = FakeTools { _ in throw ToolFailure(code: .internal, message: "Not now.", retryable: true) }
        let model = StatementModel(.income, tools: tools, clock: phone.clock, when: phone.when)
        await model.load()
        #expect(model.trouble == .refused("Not now.") && model.sections.isEmpty)
    }

    @Test("quarters and months across the turn of a year, and in a leap year", arguments: [
        ("2028-03-15T12:00:00Z", StatementPeriod.lastMonth, "Feb 1, 2028 to Feb 29, 2028"),
        ("2027-01-31T12:00:00Z", .lastMonth, "Dec 1, 2026 to Dec 31, 2026"),
        ("2027-02-10T12:00:00Z", .lastQuarter, "Oct 1, 2026 to Dec 31, 2026"),
        ("2027-05-10T12:00:00Z", .thisQuarter, "Apr 1, 2027 to May 10, 2027"),
        ("2027-05-10T12:00:00Z", .thisMonth, "May 1, 2027 to May 10, 2027"),
    ])
    func calendar(now: String, period: StatementPeriod, covers: String) throws {
        phone.clock.set(try Date(now, strategy: .iso8601))
        let model = model(.income)
        model.choose(period)
        #expect(model.covers == covers)
    }
}
