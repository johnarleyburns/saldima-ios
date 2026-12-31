// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaCore
@testable import SaldimaPresentation

@Suite("Help")
struct HelpTests {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Saldima/Resources")

    static func text(_ language: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent("Help/Help-\(language).txt"), encoding: .utf8)
    }

    @Test("a page is read with its steps, points, tips and buttons")
    func reading() throws {
        let book = HelpBook("""
            % left out
            # Money
            ## pay | Pay a bill | invoices
            ? payable, owe
            First, some words.
            1. Tap {{Bills}}, then {{Split\u{2026}}}.
            2. Pay.
            - One
            - Two
            > Take care.
            @ other, nowhere
            ## other | Another | -
            Costs 1.50. Really.
            """)
        #expect(book.groups.map(\.title) == ["Money"])
        let page = try #require(book.page("pay"))
        #expect(page.title == "Pay a bill" && page.feature == .invoices)
        #expect(page.blocks.count == 4)
        #expect(page.blocks.map { $0.lines.map(\.text) } == [["First, some words."], ["Tap Bills, then Split.", "Pay."], ["One", "Two"], ["Take care."]])
        #expect(page.blocks[1].lines[0].parts.map(\.isButton) == [false, true, false, true, false])
        #expect(book.related(to: page).map(\.id) == ["other"])
        #expect(book.page("other")?.feature == nil)
        #expect(book.page("other")?.blocks.map { $0.lines.map(\.text) } == [["Costs 1.50. Really."]])
    }

    @Test("a title comes before a word in the text, and a whole question finds something", arguments: [
        ("payroll", "payroll"), ("sales tax", "sales-tax"), ("How do I record payroll?", "payroll"), ("refund", "credit-note"),
        ("loan", "loan"), ("how do I pay myself", "owner"), ("depreciation", "equipment"), ("reconcile", "reconcile"), ("restore", "backup"),
        ("stripe", "card-fees"), ("debit", "double"), ("What is the difference between cash and accrual?", "cash-accrual"), ("mortgage", "loan"),
        ("schedule c", "schedule-c"), ("write an invoice", "invoice"), ("split", "split"), ("TAN", "german-bank"), ("bad debts", "bad-debt"),
    ])
    func looking(_ typed: String, _ id: String) throws {
        let found = try HelpBook(Self.text("en")).pages(about: typed).map(\.id)
        #expect(found.prefix(3).contains(id), "\(found.prefix(6))")
    }

    @Test("what nobody wrote about finds nothing")
    func nothing() throws {
        let book = try HelpBook(Self.text("en"))
        for typed in ["", " ", "?", "xylophone", "120.50", "zoe"] { #expect(book.pages(about: typed).isEmpty, "\(typed)") }
    }

    @Test("every page leads somewhere that exists, and names only buttons that the app has")
    func whole() throws {
        let text = try Self.text("en"), book = HelpBook(text)
        let ids = book.pages.map(\.id)
        #expect(Set(ids).count == ids.count && ids.count > 60)
        for page in book.pages {
            #expect(!page.blocks.isEmpty && !page.otherWords.isEmpty && !page.related.isEmpty, "\(page.id)")
            #expect(book.related(to: page).count == page.related.count && !page.related.contains(page.id), "\(page.id)")
        }
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.folder.appendingPathComponent("Localizable.xcstrings"))) as? [String: Any]
        let known = try #require(catalog?["strings"] as? [String: Any])
        for button in Self.buttons(text) { #expect(known[button] != nil, "\(button)") }
        // Nobody should have to ask how something works that has a page of its own.
        let explained = Set(book.pages.compactMap(\.feature)), left = Feature.allCases.filter { !explained.contains($0) }
        #expect(left == [.severalReports, .business, .importInvoices, .importLists, .help])
    }

    @Test("each translation has the same pages, steps and buttons as the English help")
    func translations() throws {
        let english = try Self.text("en"), book = HelpBook(english)
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.folder.appendingPathComponent("Help").path).filter { $0.hasPrefix("Help-") && $0 != "Help-en.txt" }
        for file in files {
            let text = try Self.text(String(file.dropFirst(5).dropLast(4))), other = HelpBook(text)
            #expect(other.groups.map { $0.pages.map(\.id) } == book.groups.map { $0.pages.map(\.id) }, "\(file)")
            for (page, its) in zip(book.pages, other.pages) {
                #expect(page.feature == its.feature && page.related == its.related, "\(file) \(page.id)")
                #expect(page.blocks.map(Self.shape) == its.blocks.map(Self.shape), "\(file) \(page.id)")
            }
            #expect(Self.buttons(text).sorted() == Self.buttons(english).sorted(), "\(file)")
        }
    }

    private static func shape(_ block: HelpBook.Block) -> String {
        switch block {
        case .text: "text"
        case .tip: "tip"
        case .steps(let lines): "steps \(lines.count)"
        case .points(let lines): "points \(lines.count)"
        }
    }

    private static func buttons(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("%") }.flatMap { $0.components(separatedBy: "{{").dropFirst().compactMap { $0.components(separatedBy: "}}").first } }
    }
}
