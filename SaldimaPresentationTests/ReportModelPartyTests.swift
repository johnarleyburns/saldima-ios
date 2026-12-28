// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On the book of which GnuCash drew the same reports. It is June 16, 2027.
@MainActor
@Suite("Reports about customers and jobs on the screen, on paper and as a table")
struct ReportModelPartyTests {
    private let phone = Phone()

    private func open() async throws -> BusinessModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/party-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Parties.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools, overview = OverviewModel(
            tools: tools, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)),
            clock: phone.clock, when: phone.when)
        await overview.refresh()
        let business = BusinessModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when)
        await business.load()
        return business
    }

    private func load(_ model: ReportModel, _ change: (ReportModel) -> Void = { _ in }) async -> ReportModel {
        model.choose(.lastYear)
        change(model)
        await model.load()
        #expect(model.trouble == nil && model.isKnown)
        return model
    }

    private func text(_ model: ReportModel) -> [String] {
        model.rows.map { row in ([row.title, row.detail] + row.amounts + [row.balance] + row.parts.map { "\($0.title) \($0.amount)" }).filter { !$0.isEmpty }.joined(separator: " | ") }
    }

    @Test("a customer: what was open, each invoice and payment, and how late the rest is")
    func customer() async throws {
        let business = try await open(), ann = try #require(business.partners.first { $0.number == "C1" })
        let model = await load(business.report(on: ann.id)), rows = text(model)
        #expect(model.title == "Ann's Shop" && model.covers == "Jan 1, 2026 to Dec 31, 2026" && !model.isChanged)
        #expect(rows.first == "Open before | $300.00")
        #expect(rows[1] == "Payment | Jan 10, 2026 \u{B7} for 1002 \u{B7} First part | \u{2212}$100.00 | $200.00")
        #expect(rows[2].hasPrefix("Payment 52 | Feb 15, 2026"))
        #expect(rows[3] == "Invoice 1003 | Mar 1, 2026 \u{B7} due Mar 31, 2026 | $285.31 | $285.31")
        #expect(rows.contains("Credit note CN1 | May 20, 2026 | \u{2212}$27.06 | $288.25"))
        #expect(rows.contains("Open | $389.25 | Added $466.31 | Paid or credited $377.06"))
        #expect(rows.suffix(3) == ["What is due", "1 to 30 days late | $100.00", "More than 90 days late | $289.25"])
        #expect(model.rows.allSatisfy { $0.account == nil && $0.transaction == nil })
        let taxed = await load(business.report(on: ann.id)) { $0.showsTax = true }
        #expect(text(taxed)[3] == "Invoice 1003 | Mar 1, 2026 \u{B7} due Mar 31, 2026 | $285.31 | $285.31 | Without tax $275.00 | Tax $10.31" && taxed.isChanged)
        taxed.resetOptions()
        #expect(!taxed.isChanged)
    }

    @Test("someone who paid ahead")
    func ahead() async throws {
        let business = try await open(), bob = try #require(business.partners.first { $0.number == "C2" })
        let rows = text(await load(business.report(on: bob.id)))
        #expect(rows.contains("Paid ahead | $50.00 | Added $424.75 | Paid or credited $474.75") && rows.suffix(2) == ["What is due", "Paid ahead | $50.00"])
        #expect(rows[0] == "Invoice 1101 | Feb 1, 2026 \u{B7} Paid | $100.00 | $100.00")
    }

    @Test("a job, a vendor and an employee, in their own words")
    func others() async throws {
        let business = try await open(), roof = try #require(business.jobs.first { $0.name == "New roof" })
        let job = await load(business.report(on: roof))
        #expect(job.title == "New roof" && text(job)[1] == "Payment | Apr 2, 2026 \u{B7} for 1003 \u{B7} On account | \u{2212}$50.00 | $235.31")
        business.kind = .bill
        let trips = try #require(business.partners.first { $0.number == "V2" })
        #expect(text(await load(business.report(on: trips.id)))[0] == "Bill B3 | Oct 1, 2026 \u{B7} due Oct 31, 2026 | $450.00 | $450.00")
        business.kind = .voucher
        let flo = try #require(business.partners.first)
        #expect(text(await load(business.report(on: flo.id)))[0].hasPrefix("Expense voucher X1 | Mar 3, 2026 \u{B7} Paid | $42.50"))
    }

    @Test("a table for a spreadsheet, and one for paper")
    func tables() async throws {
        let business = try await open(), ann = try #require(business.partners.first { $0.number == "C1" })
        let model = await load(business.report(on: ann.id)), lines = model.csv.split(separator: "\n").map(String.init)
        #expect(lines[0] == "Date,Due,Kind,Number,Description,Without tax,Tax,Added,Paid or credited,Balance" && lines[1] == "Open before,,,,,,,,,300.00")
        #expect(lines.contains("2026-03-01,2026-03-31,Invoice,1003,,275.00,10.31,285.31,,285.31") && lines.contains("2026-01-10,,Payment,,First part,,,,100.00,200.00"))
        #expect(lines.contains("Total,,,,,431.00,8.25,466.31,377.06,389.25") && lines.last == "0.00,0.00,100.00,0.00,0.00,289.25")
        let html = model.html()
        #expect(html.contains("Ann&#39;s Shop") || html.contains("Ann's Shop"))
        #expect(html.contains("$285.31") && html.contains("Mar 31, 2026") && html.contains("class=\"t\""))
    }

    @Test("what each customer brought in, in any order")
    func summary() async throws {
        _ = try await open()
        func model(_ change: (inout CustomerChoices) -> Void = { _ in }) async -> ReportModel { await load(ReportModel(.customerSummary, tools: phone.tools, clock: phone.clock, when: phone.when)) { change(&$0.customers) } }
        let usual = await model()
        #expect(usual.title == "Customer summary" && text(usual).first == "Ann's Shop | $431.00 | 100% | Sales $431.00 | Costs $0.00")
        #expect(usual.rows.suffix(2).map(\.title) == ["Without a customer", "Total"] && usual.rows.last?.isTotal == true)
        let sales = await model { ($0.order, $0.isDescending, $0.showsCosts) = (.sales, true, false) }
        #expect(sales.rows.first?.title == "Ann's Shop" && sales.rows[0].parts.count == 1 && sales.isChanged)
        #expect(await model { $0.order = .profit }.rows.first?.title == "Without a customer")
        #expect(await model { $0.showsUnused = true }.rows.contains { $0.title == "Nothing Yet" })
        #expect(await model { $0.showsInactive = true }.rows.contains { $0.title == "Gone" })
        #expect(await model { $0.isDescending = true }.rows.suffix(3).map(\.title) == ["Ann's Shop", "Without a customer", "Total"])
        #expect(usual.csv.hasPrefix("Name,Net profit,Percent of the sales,Sales,Costs\nAnn's Shop,431.00,100,431.00,0.00\n") && usual.html().contains("100%"))
    }
}
