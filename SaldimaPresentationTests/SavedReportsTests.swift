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
        let tools = phone.tools, saved = SavedReportsModel(tools: tools, ids: phone.ids)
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
}
