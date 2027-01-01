// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("Reports from files")
struct ReportFilesTests {
    private let phone = Phone()
    private let model: ReportFilesModel

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let text = """
        (define (options)
          (let ((o (gnc-new-optiondb)))
            (gnc-register-string-option o "General" "Words" "a" "" "Hello")
            (gnc-register-end-date-option o "General" "Day" "b" "")
            (gnc-register-number-plot-size-option o "Display" "Width" "a" "" 100)
            o))
        (gnc:define-report 'name "Mine" 'menu-tip "Says hello" 'options-generator options 'renderer
          (lambda (r)
            (let ((d (gnc:make-html-document)))
              (gnc:html-document-set-title! d (gnc-optiondb-lookup-value (gnc:report-options r) "General" "Words"))
              (gnc:html-document-add-object! d (gnc-print-time64 (gnc:date-option-absolute-time (gnc-optiondb-lookup-value (gnc:report-options r) "General" "Day")) "%Y-%m-%d"))
              d)))
        """

    init() async throws {
        _ = try await phone.books.add(Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/ledger-desktop.gnucash")), named: "Ledger.gnucash", clock: phone.clock, ids: phone.ids)
        model = ReportFilesModel(tools: phone.tools)
    }

    @Test("one is added, looked at, changed, and goes with every copy of the book")
    func one() async throws {
        await model.add(Data(Self.text.utf8), named: "mine.scm")
        #expect(model.problem == nil && model.files.map(\.name) == ["mine.scm"])
        let file = try #require(model.files.first), report = try #require(file.reports.first)
        #expect(report.name == "Mine" && report.tip == "Says hello")

        let page = FileReportModel(file, report, tools: phone.tools, clock: phone.clock, when: phone.when)
        await page.load()
        #expect(page.trouble == nil && page.html?.contains("<h3>Hello</h3>") == true)
        // The app decides itself how wide a page is.
        #expect(page.sections == ["General"] && page.choices.map(\.name) == ["Report name", "Words", "Day"])
        let day = page.choices[2]
        #expect(page.days(of: day).count == FileReportModel.days.count + 2 && FileReportModel.title(ofDay: "end-accounting-period") == "End of this year" && page.date(of: day) == nil)
        let before = page.question
        page.choose(.text("Good morning"), for: page.choices[1])
        page.choose(phone.when.date(of: Day("2026-02-05")!), for: day)
        #expect(page.question != before && page.isChanged && page.date(of: page.choices[2]) != nil)
        await page.load()
        #expect(page.html?.contains("<h3>Good morning</h3>") == true && page.html?.contains("2026-02-05") == true)

        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let other = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(phone.books.reportFiles(of: other.id) == phone.books.reportFiles(of: book.id) && phone.books.reportFiles(of: other.id) != nil)

        // What was chosen stays when a better file comes in the place of the old one.
        await model.add(Data(Self.text.replacing("Says hello", with: "Says it louder").utf8), named: "mine.scm")
        #expect(model.files.count == 1 && model.files[0].reports[0].tip == "Says it louder" && model.files[0].chosen["Mine"]?.count == 2)
        let again = FileReportModel(model.files[0], model.files[0].reports[0], tools: phone.tools, clock: phone.clock, when: phone.when)
        again.reset()
        await again.load()
        #expect(again.html?.contains("<h3>Hello</h3>") == true && !again.isChanged)
        await model.delete(model.files[0])
        #expect(model.files.isEmpty)
    }

    @Test("files that need each other are added together")
    func parts() async throws {
        let main = Self.text.replacing("\"Mine\"", with: "title") + "\n", use = "(load (gnc-build-userdata-path \"words.scm\"))\n", words = "(define title \"Mine\")"
        await model.add(Data((use + main).utf8), named: "mine.scm")
        #expect(model.problem == "This report also needs the file “words.scm”. Choose all its files at once." && model.files.isEmpty)
        await model.add(Data(words.utf8), named: "words.scm")
        #expect(model.problem == "There is no report in this file.")
        await model.add([("mine.scm", Data((use + main).utf8)), ("words.scm", Data(words.utf8)), ("look.css", Data("b { }".utf8))])
        #expect(model.problem == nil && model.files.map(\.name) == ["look.css", "mine.scm", "words.scm"] && model.files.map(\.reports.count) == [0, 1, 0])
        let page = FileReportModel(model.files[1], model.files[1].reports[0], tools: phone.tools, clock: phone.clock, when: phone.when)
        await page.load()
        #expect(page.trouble == nil && page.html?.contains("<h3>Hello</h3>") == true)
        await model.delete(model.files[2])
        await page.load()
        #expect(page.html == nil)
    }

    @Test("a file that does not work says why")
    func trouble() async throws {
        await model.add(Data("(display 5)".utf8), named: "a.scm")
        #expect(model.problem == "There is no report in this file.")
        await model.add(Data("(gnc-ab-trans 5)".utf8), named: "a.scm")
        #expect(model.problem == "The file has a mistake, or needs something that Saldima does not have: Unbound variable: gnc-ab-trans")
        await model.add(Data(), named: "a.scm")
        #expect(model.problem == "This file cannot be read." && model.files.isEmpty)
    }

    @Test("links lead to accounts")
    func links() {
        #expect(FileReportModel.account(in: "gnc-register:acct-guid=08a9c76561f4488a82d4e347b51f6476#") == Guid("08a9c76561f4488a82d4e347b51f6476"))
        #expect(FileReportModel.account(in: "https://example.com") == nil)
        #expect(FileReportModel.text(of: FileReportModel.color("ff8000ff")) == "ff8000")
    }
}
