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

    // MARK: Several on one page

    @Test("several reports stand on one page, each with its own days and options")
    func several() async throws {
        try await open()
        let tools = phone.tools, saves = SavedReportsModel(tools: tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        let new: @MainActor (ReportName) -> ReportModel = { [phone] in ReportModel($0, tools: tools, clock: phone.clock, when: phone.when) }
        let gains = new(.investmentGains)
        gains.portfolio.basis = .firstIn
        #expect(await saves.save(gains, as: "Gains"))

        let page = SeveralReportsModel(nil, saves: saves, ids: phone.ids, new: new)
        #expect(page.isNew && !page.canSave && page.saved.map(\.name) == ["Gains"])
        page.add(.balanceSheet)
        page.add(try #require(page.saved.first))
        page.add(.taxStatement)
        page.add(.party)
        page.add(.several)
        #expect(page.parts.map(\.model.title) == ["Balance sheet", "Gains", "Sales tax statement"] && page.parts[2].model.period == .lastQuarter && !page.canSave)
        page.name = " The year "
        #expect(await page.save())
        #expect(!page.isNew && saves.reports.map(\.name) == ["Gains", "The year"] && page.saved.count == 1)

        page.move(IndexSet(integer: 0), to: 2)
        #expect(page.parts.map(\.model.title) == ["Gains", "Balance sheet", "Sales tax statement"])
        page.move(IndexSet(integer: 2), to: 0)
        #expect(page.parts.map(\.model.title) == ["Sales tax statement", "Gains", "Balance sheet"])
        page.remove(IndexSet(integer: 0))
        page.parts[1].model.choose(.lastYear)
        await page.keepChanges()
        // The saved one is still as it was.
        page.parts[0].model.portfolio.basis = .average
        await page.keepChanges()
        #expect(saves.reports[0].settings.portfolio.basis == .firstIn)

        let stored = try #require(saves.reports.last), again = SeveralReportsModel(stored, saves: saves, ids: phone.ids, new: new)
        #expect(again.name == "The year" && again.parts.map(\.model.title) == ["Gains", "Balance sheet"] && again.parts[1].model.period == .lastYear)
        #expect(again.parts.map(\.model.settings) == page.parts.map(\.model.settings) && !again.isKnown)
        for part in again.parts { await part.model.load() }
        #expect(again.isKnown)
        let html = again.html()
        #expect(html.contains("<h1>The year</h1>") && html.contains("<h2>Gains</h2>") && html.contains("<h2>Balance sheet</h2>") && html.components(separatedBy: "<html").count == 2)

        again.remove(IndexSet(integersIn: 0..<2))
        await again.keepChanges()
        #expect(!again.canSave && saves.reports.count == 2)
        again.discard()
        #expect(again.parts.count == 2)

        // A report that a later version put on it is left out, and the page stays.
        var raw = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode([stored])) as? [[String: Any]])
        var settings = try #require(raw[0]["settings"] as? [String: Any]), parts = try #require(settings["parts"] as? [[String: Any]])
        parts[0]["report"] = "somethingNew"
        settings["parts"] = parts
        raw[0]["settings"] = settings
        let left = try SavedReportFile.read(JSONSerialization.data(withJSONObject: raw))
        #expect(left.first?.settings.parts == stored.settings.parts.map { [$0[1]] })
    }

    @Test("GnuCash's page with several reports is read, and written for it")
    func columns() throws {
        let text = try String(contentsOf: Self.root.appendingPathComponent("Fixtures/reports/saved-columns-2.8"), encoding: .utf8)
        let found = try GnuCashReports.read(text, today: Self.today, dayOf: Self.utc, ids: phone.ids)
        let page = try #require(found.reports.first { $0.name == "Everything" }), parts = try #require(page.settings.parts)
        #expect(page.report == .several && parts.map(\.report) == [.balanceSheet, .netWorth] && parts.map(\.name) == ["End of last year", ""])
        #expect(parts[0].settings.period == "lastYear" && parts[0].settings.choices.levels == nil && parts[1].settings.chart.step == .quarter && parts[1].settings.chart.look == .line)
        #expect(Set(found.unknown) == ["Page", "Sample Graphs"] && found.leftOut.isEmpty)

        let ours = GnuCashReports.write([page], today: Self.today), again = try GnuCashReports.read(ours, today: Self.today, dayOf: Self.utc, ids: phone.ids)
        let back = try #require(again.reports.first)
        #expect(back.id == page.id && back.name == page.name && back.settings.parts?.map(\.settings) == parts.map(\.settings) && back.settings.parts?.map(\.name) == parts.map(\.name))
        #expect(again.unknown.isEmpty && again.leftOut.isEmpty)
        // GnuCash 5.16 opens this very text and draws both.
        let golden = Self.root.appendingPathComponent("Fixtures/reports/columns-by-saldima.scm")
        #expect((try? ours == String(contentsOf: golden, encoding: .utf8)) == true, "TEXT\n\(ours)\nEND")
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
        #expect(found.unknown == ["Page"] && found.leftOut.isEmpty)
        func one(_ name: String) throws -> SavedReport { try #require(found.reports.first { $0.name == name }) }
        let sheet = try one("My \"sheet\"")
        #expect(sheet.report == .balanceSheet && sheet.id.rawValue == "f56c8b1c8a7f4880b1462d75d3187aaf" && sheet.settings.period == "lastYear" && sheet.settings.choices.levels == nil)
        #expect(sheet.settings.choices.prices == .averageCost && sheet.settings.choices.parents == .hidden && sheet.settings.choices.hasSubtotals && sheet.settings.choices.untotalled == [.equity])
        let whole = try one("Another").settings.choices
        #expect(whole.showsEarnings && whole.levels == nil && whole.prices == .averageCost)
        let months = try one("Monate")
        #expect(months.report == .incomeStatement && months.settings.choices.step == .month && months.settings.choices.levels == 2 && months.settings.choices.parents == .total && months.settings.period == "lastQuarter")
        let bank = try one("Bank"), ledger = bank.settings.ledger
        #expect(bank.report == .transactionReport && ledger.accounts?.count == 2 && ledger.search.text == "ought" && !ledger.search.ignoresCase && !ledger.columns.contains(.memo))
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

    /// Options that change what a report says, and that are not here yet. It may only become shorter.
    private static let stillMissing = [
        "Accounts/Account", "Accounts/Account Display Depth", "Accounts/Accounts", "Accounts/Always show sub-accounts", "Accounts/Include Sub-Accounts",
        "Accounts/Include Trading Accounts in report", "Accounts/Include accounts with no lots", "Accounts/Include accounts with no shares",
        "Accounts/Levels of Subaccounts", "Columns/Group gains by age (short term and long term)", "Columns/Long term gains age (years)",
        "Columns/Show CAGR columns", "Columns/Show ROI columns", "Columns/Show bought columns", "Columns/Show date columns", "Columns/Show end columns",
        "Columns/Show realized gain columns", "Columns/Show sold columns", "Columns/Show unrealized gain columns", "Commodities/Common Currency",
        "Commodities/Show Exchange Rates", "Currency/Common Currency", "Display/Account Balance", "Display/Account Code", "Display/Account Description",
        "Display/Account Notes", "Display/Account Type", "Display/Currency conversion date", "Display/Include trading accounts total", "Display/Invoice",
        "Display/Label the trading accounts section", "Display/Other Account Code", "Display/Price", "Display/Shares", "Display/Show Budget Notes",
        "Display/Show Column with Totals", "Display/Show lot split rows", "Expense Accounts/Expense Accounts", "General/Action field filter for fees",
        "General/Include collapsed periods after selected.", "General/Include collapsed periods before selected.", "General/Price Source",
        "Income Accounts/Income Accounts", "Merchandising/Gross adjustment accounts.", "Merchandising/Income summary accounts",
        "Sorting/Show Account Description", "Validation/Include only accounts with warnings", "Validation/Warn if a lot has a blank title",
        "Validation/Warn if a lot has more than one bought split", "Validation/Warn if a lot's balance drops below zero",
        "Validation/Warn if a split is not assigned to a lot", "Validation/Warn if the 'Realized Gain/Loss' split(s) sum does not match the computed gains",
        "Validation/Warn if the account balance does not match the computed lots' end balance",
    ]

    /// `options.json` is what GnuCash 5.16 says its options are (scripts/report-options.py).
    @Test("every option of every report is known here, or is left out on purpose")
    func options() throws {
        let all = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/reports/options.json")))
        var missing: [String: [String]] = [:]
        for template in GnuCashReports.templates {
            let options = try #require(all[template.name]), dates = GnuCashReports.dateKeys(template), known = Set(GnuCashReports.fields(template).map(\.key) + [dates.to] + [dates.from].compactMap(\.self))
            for key in options.keys where !known.contains(key) && !GnuCashReports.isOnlyLook(key) { missing[key, default: []].append(template.name) }
        }
        #expect(missing.keys.sorted() == Self.stillMissing.sorted(), "\(missing.sorted { $0.key < $1.key }.map { "\n\($0.key) | \($0.value.sorted().joined(separator: ", "))" }.joined())")
    }

    @Test("a file is taken in, and says what is missing")
    func takesIn() async throws {
        try await open()
        let saved = SavedReportsModel(tools: phone.tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        // With an option of some later version.
        let file = try Data(String(contentsOf: Self.root.appendingPathComponent("Fixtures/reports/saved-reports-2.8"), encoding: .utf8).replacing("Show Exchange Rates", with: "Show Something New").utf8)
        #expect(saved.file == nil)
        await saved.takeIn(file)
        #expect(saved.reports.count == 8 && saved.problem == nil && saved.file?.contains("gnc:define-report") == true)
        #expect(saved.notice?.hasPrefix("Reports taken in: 8.") == true && saved.notice?.contains("Page") == true && saved.notice?.contains("Show Something New") == true)
        // Once more changes nothing.
        await saved.takeIn(file)
        #expect(saved.reports.count == 8)
        await saved.takeIn(Data("(oops".utf8))
        #expect(saved.notice == "This is not a file with saved reports of GnuCash." && saved.reports.count == 8)
    }
}
