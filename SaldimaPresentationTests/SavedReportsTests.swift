// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@Suite("Saved reports")
@MainActor
struct SavedReportsTests {
    private let phone = Phone()

    private func open() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/portfolio-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Shares.gnucash", clock: phone.clock, ids: phone.ids)
    }

    @Test("a report keeps all that was chosen, under a name, with the book")
    func keeps() async throws {
        try await open()
        let tools = phone.tools, saved = SavedReportsModel(tools: tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        func new(_ report: ReportName) -> ReportModel { ReportModel(report, tools: tools, clock: phone.clock, when: phone.when) }
        await saved.load()
        #expect(saved.reports.isEmpty)
        let sheet = new(.balanceSheet)
        #expect(saved.suggestion(for: sheet) == "Balance sheet")
        sheet.choices.step = .month
        sheet.choices.parents = .own
        sheet.choices.levels = nil
        sheet.choose(.lastYear)
        #expect(await saved.save(sheet, as: "  Months of last year "))
        #expect(saved.reports.map(\.name) == ["Months of last year"] && sheet.title == "Months of last year" && saved.suggestion(for: sheet) == "Months of last year")
        let gains = new(.investmentGains)
        (gains.portfolio.basis, gains.portfolio.showsEmpty) = (.firstIn, true)
        gains.choose(.custom)
        gains.pickedFrom = try #require(phone.when.date(of: Day("2025-01-01")!))
        gains.pickedTo = try #require(phone.when.date(of: Day("2025-12-31")!))
        #expect(await saved.save(gains, as: "Gains"))
        #expect(saved.reports.map(\.name) == ["Gains", "Months of last year"])

        // Opened again, it is the same.
        for (old, one) in [(gains, saved.reports[0]), (sheet, saved.reports[1])] {
            let again = new(one.report)
            again.settings = one.settings
            #expect(again.settings == old.settings && again.question == old.question)
        }
        // The same name takes the place of the old one, and another one does not.
        gains.portfolio.basis = .lastIn
        #expect(await saved.save(gains, as: "gains"))
        #expect(saved.reports.count == 2 && saved.reports[0].name == "gains" && saved.reports[0].settings.portfolio.basis == .lastIn)
        #expect(await saved.save(gains, as: " ") == false)
        #expect(saved.problem == "Give it a name.")

        // It goes with every copy of the book.
        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let again = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(phone.books.reports(of: again.id) == phone.books.reports(of: book.id) && phone.books.reports(of: again.id) != nil)
        let beside = try await phone.books.addCopy(Data(contentsOf: phone.books.file(of: book.id)), named: "Beside", attachmentsOf: book.id, clock: phone.clock, ids: phone.ids)
        #expect(phone.books.reports(of: beside.id) != nil)
        await saved.delete(saved.reports[0])
        #expect(saved.reports.map(\.name) == ["Months of last year"])
    }

    @Test("what another version of the app wrote is read as far as it is known")
    func versions() throws {
        var settings = ReportSettings()
        settings.choices.levels = 5
        let one = SavedReport(id: phone.ids.guid(), name: "One", report: .balanceSheet, settings: settings), two = SavedReport(id: phone.ids.guid(), name: "Two", report: .cashFlow, settings: .init())
        var parts = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode([one, two])) as? [[String: Any]])
        var old = try #require(parts[0]["settings"] as? [String: Any])
        old["lots"] = nil
        old["capitalizes"] = nil
        parts[0]["settings"] = old
        parts[1]["report"] = "somethingNew"
        #expect(try SavedReportFile.read(JSONSerialization.data(withJSONObject: parts)) == [one])
        #expect(SavedReportFile.read(Data("no".utf8)).isEmpty)
    }

    // MARK: GnuCash

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let today = Day("2026-12-29")!

    private static func utc(_ date: Date) -> Day { Day(String(date.formatted(.iso8601).prefix(10)))! }

    /// What GnuCash 5.16 kept, from scripts/make-saved-reports.py.
    private func theirs() throws -> GnuCashReports.Found {
        try GnuCashReports.read(String(contentsOf: Self.root.appendingPathComponent("Fixtures/reports/saved-reports-2.8"), encoding: .utf8), today: Self.today, dayOf: Self.utc, ids: phone.ids)
    }

    @Test("the reports that GnuCash keeps are read with their options")
    func fromGnuCash() throws {
        let found = try theirs()
        #expect(Set(found.unknown) == ["Page", "Another"] && found.leftOut == ["Show Exchange Rates"])
        func one(_ name: String) throws -> SavedReport { try #require(found.reports.first { $0.name == name }) }
        let sheet = try one("My \"sheet\"")
        #expect(sheet.report == .balanceSheet && sheet.id.rawValue == "f56c8b1c8a7f4880b1462d75d3187aaf" && sheet.settings.period == "lastYear" && sheet.settings.choices.levels == nil)
        #expect(sheet.settings.choices.prices == .averageCost && sheet.settings.choices.parents == .hidden && sheet.settings.choices.hasSubtotals && sheet.settings.choices.untotalled == [.equity])
        let months = try one("Monate")
        #expect(months.report == .incomeStatement && months.settings.choices.step == .month && months.settings.choices.levels == 2 && months.settings.choices.parents == .total && months.settings.period == "lastQuarter")
        let bank = try one("Bank"), ledger = bank.settings.ledger
        #expect(bank.report == .transactionReport && ledger.accounts?.count == 2 && ledger.with?.count == 1 && ledger.search.text == "ought" && !ledger.search.ignoresCase && !ledger.columns.contains(.memo))
        #expect(ledger.first.key == .date && ledger.first.period == .quarter && bank.settings.period == "custom" && bank.settings.from == Day("2025-02-01") && bank.settings.to == Day("2025-06-30"))
        let worth = try one("Net worth").settings.chart
        #expect(worth.look == .line && worth.step == .quarter && !worth.hasBoth && worth.hasNet)
        let shares = try one("Shares")
        #expect(shares.report == .investmentGains && shares.settings.portfolio.basis == .firstIn && shares.settings.portfolio.accounts?.count == 1 && shares.settings.period == "thisYear")
        #expect(try one("Alder").settings.chart.unit == UnitCard(space: "INVENTED", code: "ALDR") && one("Alder").settings.chart.quotes == .list)
        #expect(try one("Ahead").settings.chart.reserve == Amount("250.00"))
    }

    @Test("what is written for GnuCash is read again as it was, from every report")
    func toGnuCash() throws {
        let theirs = try theirs().reports
        let text = GnuCashReports.write(theirs, today: Self.today), again = try GnuCashReports.read(text, today: Self.today, dayOf: Self.utc, ids: phone.ids)
        #expect(again.reports == theirs && again.leftOut.isEmpty && again.unknown.isEmpty)
        // GnuCash 5.16 opens this very text, and has the same options.
        let golden = Self.root.appendingPathComponent("Fixtures/reports/saved-by-saldima.scm")
        #expect(try text == String(contentsOf: golden, encoding: .utf8), "TEXT\n\(text)\nEND")
        for template in GnuCashReports.templates {
            let one = SavedReport(id: phone.ids.guid(), name: "Näme \\ \"\(template.name)\"", report: template.report, settings: template.usual)
            let back = try GnuCashReports.read(GnuCashReports.write([one], today: Self.today), today: Self.today, dayOf: Self.utc, ids: phone.ids)
            #expect(back.reports == [one] && back.leftOut.isEmpty, "\(template.name)")
            // Every line of the table does in one direction what it does in the other.
            for field in GnuCashReports.fields(template) {
                guard let value = field.read(template.usual) else { continue }
                var settings = template.usual
                #expect(field.write(value, &settings) && settings == template.usual, "\(template.name): \(field.key)")
            }
        }
        let page = SavedReport(id: phone.ids.guid(), name: "Letters", report: .party, settings: .init())
        #expect(GnuCashReports.write([page], today: Self.today).isEmpty)
    }

    @Test("a file is taken in, and says what is missing")
    func takesIn() async throws {
        try await open()
        let saved = SavedReportsModel(tools: phone.tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        let file = try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/reports/saved-reports-2.8"))
        #expect(saved.file == nil)
        await saved.takeIn(file)
        #expect(saved.reports.count == 7 && saved.problem == nil && saved.file?.contains("gnc:define-report") == true)
        #expect(saved.notice?.hasPrefix("Reports taken in: 7.") == true && saved.notice?.contains("Another") == true && saved.notice?.contains("Show Exchange Rates") == true)
        // Once more changes nothing.
        await saved.takeIn(file)
        #expect(saved.reports.count == 7)
        await saved.takeIn(Data("(oops".utf8))
        #expect(saved.notice == "This is not a file with saved reports of GnuCash." && saved.reports.count == 7)
    }
}
