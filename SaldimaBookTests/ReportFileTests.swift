// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore
import Testing

@testable import SaldimaBook

/// Files with reports, about a book that desktop GnuCash wrote and was asked about (scripts/report-file-answers.py).
@Suite("Files with reports")
struct ReportFileTests {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    private static let english = Locale(identifier: "en_US")

    private struct Answers: Decodable {
        struct Answer: Decodable {
            let line: String
            let answer: String
        }

        let book: String
        let day: String
        let answers: [Answer]
    }

    private func book(_ day: String = "2026-12-31", _ name: String = "ledger-desktop") async throws -> (store: BookStore, book: SchemeBook) {
        let store = try BookStore(url: Self.fixtures.appendingPathComponent("books/\(name).gnucash"))
        return (store, try await store.schemeBook(now: SchemeDates.neutral(SchemeDates.time(day) ?? 0)))
    }

    private func file(_ name: String) throws -> ReportFile {
        ReportFile(text: try String(contentsOf: Self.fixtures.appendingPathComponent("scheme/pages/\(name).scm"), encoding: .utf8))
    }

    /// GnuCash writes "17." for 17 where no decimals are needed.
    private static func withoutPoint(_ text: String) -> String { text.replacing(/([0-9])\.(?=[ "])/) { String($0.output.1) } }

    @Test("each word answers what GnuCash answers", arguments: ["report-words", "report-currencies", "report-trade", "report-budgets"])
    func words(_ name: String) async throws {
        let answers = try JSONDecoder().decode(Answers.self, from: Data(contentsOf: Self.fixtures.appendingPathComponent("answers/\(name).json")))
        #expect(answers.answers.count > 20)
        let book = try await book(answers.day, answers.book).book, lines = answers.answers.map(\.line)
        let all = try DeepStack.run {
            let machine = try SchemeMachine(), desk = try SchemeDesk(book, Self.english)
            try SchemeLibrary(desk: desk, machine: machine).add()
            return try lines.map { line in
                do { return try machine.run(line).written } catch let error as SchemeError { return "error: \(error.key) \(error.message)" }
            }
        }
        for (one, found) in zip(answers.answers, all) {
            if one.answer == "#<unspecified>", !found.hasPrefix("error") { continue }
            #expect(found == Self.withoutPoint(one.answer.replacing("\\u2009", with: "\u{2009}")), "\(one.line)")
        }
    }

    /// The same whatever the order of what is in a tag, and with this app's sign between accounts.
    private static func plain(_ html: String) -> [String] {
        html.replacing("Assets.", with: "Assets:").replacing("Income.", with: "Income:").replacing("Expenses.", with: "Expenses:").replacing("Office.", with: "Office:")
            .split(separator: "\n").map { line in
                line.split(separator: "<", omittingEmptySubsequences: false).map { piece in
                    guard let end = piece.firstIndex(of: ">") else { return String(piece) }
                    let words = piece[..<end].split(separator: "\" ").map { $0.replacing("\"", with: "").trimmingCharacters(in: .whitespaces) }
                    let first = words.first.map { $0.split(separator: " ", maxSplits: 1).map(String.init) } ?? []
                    return (first.prefix(1) + (first.dropFirst() + words.dropFirst()).sorted()).joined(separator: " ") + piece[end...]
                }.joined(separator: "<")
            }
    }

    @Test("a page looks like that of GnuCash", arguments: ["sampler", "looks"])
    func pages(_ name: String) async throws {
        let file = try file(name), book = try await book().book, report = try #require(try file.reports(book, Self.english).first)
        let page = try file.page(report.id, [:], book, Self.english).html
        let start = try #require(page.range(of: "<body>")), end = try #require(page.range(of: "</body>"))
        let made = Self.plain(String(page[start.upperBound..<end.lowerBound]))
        let wanted = Self.plain(try String(contentsOf: Self.fixtures.appendingPathComponent("answers/report-pages/\(name).html"), encoding: .utf8))
        #expect(made.count == wanted.count)
        for (one, other) in zip(made, wanted) where one != other { Issue.record("\(one)\ninstead of\n\(other)") }
    }

    @Test("what can be chosen changes the page")
    func choices() async throws {
        let file = try file("sampler"), (store, _) = try await book()
        let report = try #require(try await store.reports(in: file, today: "2026-12-31", locale: Self.english).first)
        #expect(report.name == "Sampler")
        #expect(report.choices.map(\.id) == ["Accounts/Accounts", "Display/Show codes", "General/Report name", "General/Words"])
        guard case .accounts(let all) = report.choices[0].value else {
            Issue.record("no accounts")
            return
        }
        #expect(all.count == 14)
        let page = try await store.page(
            of: report.id, in: file, ["Accounts/Accounts": .accounts(Array(all.prefix(1))), "Display/Show codes": .flag(false), "General/Words": .text("Other words")], today: "2026-12-31", locale: Self.english).html
        #expect(page.contains("<h3>Other words</h3>"))
        #expect(!page.contains(">1100<"))
        #expect(!page.contains("Assets:Cash"))
        #expect(page.contains("default-src 'none'"))
    }

    @Test("every kind of choice goes there and back")
    func kinds() async throws {
        let text = """
            (define (options)
              (let ((o (gnc-new-optiondb)))
                (gnc-register-number-range-option o "G" "Num" "a" "" 5 1 10 1)
                (gnc-register-multichoice-option o "G" "One" "b" "" 'x (list (vector 'x "X") (vector 'y "Y")))
                (gnc-register-list-option o "G" "Many" "c" "" 'x (list (vector 'x "X") (vector 'y "Y")))
                (gnc-register-start-date-option o "G" "Day" "d" "")
                (gnc-register-currency-option o "G" "Cur" "e" "" (gnc-default-report-currency))
                (gnc-register-account-sel-limited-option o "G" "Acc" "f" "" '() (list ACCT-TYPE-BANK))
                (gnc-register-color-option o "G" "Color" "g" "" "ff0000ff")
                o))
            (gnc:define-report 'name "Kinds" 'options-generator options 'renderer
              (lambda (r)
                (let ((d (gnc:make-html-document)))
                  (gnc:options-for-each (lambda (o) (gnc:html-document-add-object! d (object->string (if (equal? (gnc:option-name o) "Acc") (xaccAccountGetName (gnc:option-value o)) (gnc:option-value o))))) (gnc:report-options r))
                  d)))
            """
        let file = ReportFile(text: text), book = try await book().book, report = try #require(try file.reports(book, Self.english).first)
        #expect(report.choices.map(\.value).prefix(4) == [.number(5), .one("x"), .several(["x"]), .day("start-accounting-period")])
        #expect(report.choices[4].value == .one("CURRENCY::USD") && report.choices[4].kind == .one([.init(key: "CURRENCY::USD", title: "US Dollar (USD)")]))
        #expect(report.choices[1].kind == .one([.init(key: "x", title: "X"), .init(key: "y", title: "Y")]))
        let chosen: [String: ReportChoice.Value] = [
            "G/Num": .number(7), "G/One": .one("y"), "G/Many": .several(["x", "y"]), "G/Day": .day("2026-02-05"), "G/Cur": .one("CURRENCY::EUR"), "G/Color": .text("00ff00ff"),
        ]
        let page = try file.page("Kinds", chosen, book, Self.english).html
        #expect(page.contains("7.0y(x y)(absolute . 1770249600)#<Commodity EUR>\"Bank\"\"00ff00ff\"\"Kinds\""))
        // What does not fit leaves things as they are.
        #expect(try file.page("Kinds", ["G/Num": .number(70), "G/One": .one("z")], book, Self.english).html.contains("5.0x"))
    }

    @Test("an invoice, a customer and a budget can be chosen")
    func things() async throws {
        let text = """
            (define (options)
              (let ((o (gnc-new-optiondb)))
                (gnc-register-invoice-option o "G" "Invoice" "a" "" '())
                (gnc-register-owner-option o "G" "Vendor" "b" "" '() GNC-OWNER-VENDOR)
                (gnc-register-budget-option o "G" "Budget" "c" "" (gnc-budget-get-default (gnc-get-current-book)))
                o))
            (gnc:define-report 'name "Things" 'options-generator options 'renderer
              (lambda (r)
                (let ((d (gnc:make-html-document)) (i (gnc-optiondb-lookup-value (gnc:report-options r) "G" "Invoice")))
                  (gnc:html-document-add-object! d (if (null? i) "nothing" (gncInvoiceGetID i)))
                  d)))
            """
        let file = ReportFile(text: text), book = try await book("2026-12-31", "business-desktop").book, report = try #require(try file.reports(book, Self.english).first)
        #expect(report.choices.map(\.value).prefix(3) == [.one("()"), .one("()"), .one("()")])
        guard case .one(let invoices) = report.choices[0].kind, case .one(let vendors) = report.choices[1].kind else {
            Issue.record("nothing to choose from")
            return
        }
        #expect(invoices.contains { $0.title == "1001, Example Client" } && vendors.map(\.title).dropFirst() == ["Paper House"])
        #expect(try file.page("Things", [:], book, Self.english).html.contains("nothing"))
        let chosen = try #require(invoices.first { $0.title == "1001, Example Client" })
        let page = try file.page("Things", ["G/Invoice": .one(chosen.key)], book, Self.english)
        #expect(page.html.contains("1001</body>") && page.choices[0].value == .one(chosen.key))
    }

    @Test("mistakes and files without an end are told")
    func trouble() async throws {
        let book = try await book().book
        #expect(throws: ReportFile.Trouble(message: "Unbound variable: gnc-ab-trans", isEndless: false)) { try ReportFile(text: "(gnc-ab-trans 5)").reports(book, Self.english) }
        let endless = ReportFile(text: "(gnc:define-report 'name \"E\" 'renderer (lambda (r) (let loop () (loop))))")
        #expect(throws: ReportFile.Trouble(message: "It takes too long, and was stopped.", isEndless: true)) { try endless.page("E", [:], book, Self.english, limit: 100_000) }
        #expect(try ReportFile(text: "(display 5)").reports(book, Self.english).isEmpty)
    }

    @Test("a chart is drawn without any program in the page")
    func chart() async throws {
        let text = """
            (gnc:define-report 'name "Chart" 'renderer (lambda (r)
              (let ((d (gnc:make-html-document)) (c (gnc:make-html-chart)))
                (gnc:html-chart-set-type! c 'bar)
                (gnc:html-chart-set-title! c "A <b>")
                (gnc:html-chart-set-data-labels! c '("Jan" "Feb"))
                (gnc:html-chart-add-data-series! c "In" '(5 10) "blue")
                (gnc:html-chart-add-data-series! c "Out" '(3 -4) "\\" onload=\\"x")
                (gnc:html-document-add-object! d c)
                d)))
            """
        let page = try ReportFile(text: text).page("Chart", [:], try await book().book, Self.english).html
        #expect(page.contains("<svg"))
        #expect(page.components(separatedBy: "<rect").count == 5)
        #expect(page.contains("A &lt;b&gt;"))
        #expect(!page.contains("onload") && !page.contains("<script"))
    }

    @Test("a file finds what it needs in the others, and says which one is not there")
    func parts() async throws {
        let main = """
            (define-module (gnucash reports mine sales))
            (use-modules (gnucash engine) (srfi srfi-1))
            (use-modules (gnucash reports mine util))
            (load (gnc-build-userdata-path "reports/words.scm"))
            (gnc:define-report 'version 1 'name greeting 'report-guid "1" 'renderer (lambda (r) (let ((d (gnc:make-html-document))) (gnc:html-document-add-object! d (shout greeting)) d)))
            """
        let util = "(define-module (gnucash reports mine util) #:export (shout))\n(define-syntax-rule (twice x) (string-append x x))\n(define (shout x) (twice x))\n(gnc:define-report 'version 1 'name \"Inner\" 'report-guid \"2\" 'renderer shout)"
        let words = "(define greeting \"Hello\")"
        let book = try await book().book
        let whole = ReportFile(text: main, others: ["helpers.scm": util, "words.scm": words, "other.scm": "(this is broken"])
        #expect(try whole.reports(book, Self.english).map(\.name) == ["Hello"])
        #expect(try whole.page("1", [:], book, Self.english).html.contains("HelloHello"))
        #expect(throws: ReportFile.Trouble(message: "words.scm", isEndless: false, lacks: "words.scm")) { try ReportFile(text: main, others: ["helpers.scm": util]).reports(book, Self.english) }
        let lonely = "(use-modules (gnucash reports mine util))\n(shout \"x\")"
        #expect(throws: ReportFile.Trouble(message: "(gnucash reports mine util)", isEndless: false, lacks: "(gnucash reports mine util)")) { try ReportFile(text: lonely).reports(book, Self.english) }
        let styled = ReportFile(text: "(define css (call-with-input-file (gnc-build-userdata-path \"look.css\") get-string-all)) (gnc:define-report 'name css 'renderer (lambda (r) css))", others: ["look.css": "b { }"])
        #expect(try styled.reports(book, Self.english).map(\.name) == ["b { }"])
        // Files that need each other end, too.
        #expect(try ReportFile(text: "(load \"a.scm\")", others: ["a.scm": "(load \"b.scm\")", "b.scm": "(load \"a.scm\")"]).reports(book, Self.english).isEmpty)
    }

    /// What GnuCash's own gnc-sx-all-instantiate-cashflow-all answers for the same book.
    @Test("a file can ask what the scheduled entries will bring")
    func planned() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let store = try BookStore(url: root.appendingPathComponent("Fixtures/books/schedule-desktop.gnucash"))
        let text = """
            (use-modules (sw_expressions))
            (define flows (gnc-sx-all-instantiate-cashflow-all (gnc-dmy2time64 1 7 2026) (gnc-dmy2time64-end 31 7 2026)))
            (gnc:define-report 'name (string-join (sort (hash-map->list (lambda (k v) (string-append (substring k 0 4) " " (number->string v))) flows) string<?) ", ") 'renderer (lambda (r) ""))
            """
        let found = try await store.reports(in: ReportFile(text: text), today: "2026-06-30", locale: Self.english)
        #expect(found.map(\.name) == ["0410 79/4, 6ad7 175, 8678 -2100, a45b 1200, b23c 12031/20, c049 1111/100, e5f9 9259/100"])
    }
}
