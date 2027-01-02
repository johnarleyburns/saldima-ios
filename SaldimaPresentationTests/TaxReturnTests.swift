// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On the book of which GnuCash drew the same report. It is June 16, 2027.
@MainActor
@Suite("The American tax return on the screen, on paper and as a file")
struct TaxReturnTests {
    private let phone = Phone()

    private func open() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/tax-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Taxes.gnucash", clock: phone.clock, ids: phone.ids)
    }

    private func report(_ change: (ReportModel) -> Void = { _ in }) async -> ReportModel {
        let model = ReportModel(.taxReturn, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        change(model)
        await model.load()
        #expect(model.trouble == nil && model.isKnown)
        return model
    }

    private func text(_ model: ReportModel) -> [String] {
        model.rows.map { ([String(repeating: "-", count: $0.depth) + $0.title, $0.detail] + $0.amounts).filter { !$0.isEmpty }.joined(separator: " | ") }
    }

    @Test("line by line, with the file for tax programs")
    func lines() async throws {
        try await open()
        let model = await report()
        let rows = text(model)
        #expect(model.title == "US tax return" && model.covers == "Jan 1, 2026 to Dec 31, 2026" && !model.isChanged)
        #expect(Array(rows.prefix(8)) == [
            "On no form", "Only in this report | $7.00", "-Not on a form | $7.00", "Form 1040", "Other income-misc. | TXF 257 | $25.00", "-Prizes | $25.00",
            "Fed est. tax, qrtrly | TXF 521 | $2,100.00", "-Quarterly | $2,100.00",
        ])
        let interest = try #require(rows.firstIndex { $0.hasPrefix("Interest income") })
        #expect(Array(rows[interest..<(interest + 7)]) == [
            "Interest income | TXF 287 | $28.11", "-A bond | $4.00", "-First Bank | $12.34", "-Second Bank | $8.77", "-Third Bank | $3.00", "--Checking there | $1.00", "--Savings there | $2.00",
        ])
        #expect(rows.contains("Schedule C") && rows.contains("Schedule C (2)") && !rows.contains { $0.contains("Supplies") })
        #expect(model.caveat == "No line of the return fits these accounts: Retirement, Marked only, Wrong side. Sales of shares are not in the TXF file. Enter them in the tax program.")
        #expect(model.txf?.hasPrefix("V042\r\nASaldima\r\nD06/16/2027\r\n^\r\n") == true)
        #expect(model.csv.hasPrefix("Form,Line,TXF,Paid by or to,Account,Date,Number,Description,Notes,Memo,Other accounts,Amount\n"))
        #expect(model.csv.contains("\nSchedule C,Advertising,304,,Ads,2026-02-14,103,Ad in the paper,Half page,Spring,Bank,250.00\n"))
        #expect(model.html().contains("Schedule C (2)"))

        let long = await report { ($0.tax.showsTransactions, $0.tax.showsUnused) = (true, true) }
        #expect(long.isChanged && text(long).contains("--Ad in the paper | Feb 14, 2026 \u{B7} 103 \u{B7} Half page \u{B7} Spring \u{B7} Bank | $250.00") && text(long).contains("Supplies | TXF 301 | $0.00"))
        long.resetOptions()
        #expect(!long.isChanged)
    }

    @Test("this year is the whole year, and early in a year it is about the last one")
    func years() async throws {
        try await open()
        let model = await report { $0.choose(.thisYear) }
        #expect(model.covers == "Jan 1, 2027 to Dec 31, 2027")
        #expect(ReportModel(.taxReturn, tools: phone.tools, clock: phone.clock, when: phone.when).period == .thisYear)
        // On June 16, 2027 the third one has begun, and the fourth was in the year before.
        for (period, covers) in [
            (StatementPeriod.estimateOne, "Jan 1, 2027 to Mar 31, 2027"), (.estimateTwo, "Apr 1, 2027 to May 31, 2027"), (.estimateThree, "Jun 1, 2027 to Jun 16, 2027"),
            (.estimateFour, "Sep 1, 2026 to Dec 31, 2026"),
        ] {
            model.choose(period)
            #expect(model.covers == covers && model.periods.contains(period))
        }
        #expect(ReportModel(.taxReturn, tools: phone.tools, clock: ManualClock(Date(timeIntervalSince1970: 1_804_000_000)), when: phone.when).period == .lastYear)
    }

    @Test("accounts are put on lines, and taken off")
    func places() async throws {
        try await open()
        var changes = 0
        let model = TaxReturnModel(tools: phone.tools) { changes += 1 }
        await model.load()
        #expect(model.filer == "Pat Example" && model.kind == .person)
        let food = try #require(model.accounts(ofIncome: false).first { $0.name == "Food" }), shop = try #require(model.accounts(ofIncome: true).first { $0.name == "Shop" })
        #expect(model.words(food).isEmpty && model.words(shop) == "Schedule C: Gross receipts")
        #expect(model.forms(for: food, matching: "advert").first == .init(title: "Schedule C", lines: [try #require(TaxLine.of(304))]))
        #expect(!model.forms(for: shop).contains { $0.lines.contains { !$0.takesIncome } })

        await model.place(TaxPlace(code: "304", copy: 2), for: food.id)
        #expect(model.problem == nil && model.account(food.id).map(model.words) == "Schedule C (2): Advertising")
        await model.place(TaxPlace(code: "293"), for: food.id)
        #expect(model.problem == "This line does not fit the account.")
        await model.place(nil, for: food.id)
        #expect(model.problem == nil && model.account(food.id)?.place == nil)

        model.filer = "Pat and Kim"
        await model.saveFiler(kind: .smallCorporation)
        #expect(model.kind == .smallCorporation && changes == 3)
        let report = await report()
        // Its accounts are on lines of a person, which a company does not have.
        #expect(report.txf == nil && report.taxCaveat?.contains("Ads") == true && !report.rows.contains { $0.title == "Advertising" })
        #expect(model.account(shop.id).map(model.words) == "Line 293" && model.extras(for: food).isEmpty)
        let bank = try #require(model.accounts(on: .assets).first { $0.name == "Bank" })
        #expect(model.forms(for: bank).map(\.title) == ["Form 1120-S, Schedule L"] && model.forms(for: shop, matching: "royal").first?.lines.map(\.name) == ["6 Royalties"])
        await model.place(TaxPlace(code: "1535"), for: bank.id)
        await model.place(TaxPlace(code: "1259"), for: shop.id)
        await model.place(TaxPlace(code: "1535"), for: shop.id)
        #expect(model.problem == "This line does not fit the account." && model.account(bank.id).map(model.words) == "Form 1120-S, Schedule L: 1 Cash")
        let new = await self.report()
        new.tax.showsTransactions = true
        await new.load()
        #expect(new.txf?.contains("N1259") == true && new.rows.contains { $0.title == "1 Cash" } && new.rows.contains { $0.title == "Balance before" })
    }

    @Test("a book without a return says so")
    func none() async throws {
        try await phone.addBook()
        let model = await report()
        #expect(model.rows.isEmpty && model.txf == nil && model.nothingToDraw == "No account with money in this time is on the return.")
    }
}
