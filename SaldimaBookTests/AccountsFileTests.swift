// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import SaldimaCore
import SaldimaTestKit
import Testing

@testable import SaldimaBook

@Suite("Starting accounts from a file")
struct AccountsFileTests {
    private func account(_ number: Int, _ name: String, _ type: String, in parent: Int?, code: String = "", more: String = "") -> String {
        func id(_ number: Int) -> String { String(repeating: "0", count: 30) + String(format: "%02d", number) }
        return """
            <gnc:account version="2.0.0"><act:name>\(name)</act:name><act:id type="new">\(id(number))</act:id><act:type>\(type)</act:type>
            \(code.isEmpty ? "" : "<act:code>\(code)</act:code>")\(more)
            \(parent.map { "<act:parent type=\"new\">\(id($0))</act:parent>" } ?? "")</gnc:account>
            """
    }

    /// Built like the lists that come with GnuCash, with names of our own.
    private var example: Data {
        let names = ["act", "gnc", "gnc-act", "slot", "cmdty"].map { "xmlns:\($0)=\"http://www.gnucash.org/XML/\($0)\"" }.joined(separator: " ")
        let mark = """
            <act:slots><slot><slot:key>tax-US</slot:key><slot:value type="frame"><slot><slot:key>code</slot:key><slot:value type="string">K81</slot:value></slot></slot:value></slot>
            <slot><slot:key>tax-related</slot:key><slot:value type="integer">1</slot:value></slot></act:slots>
            """
        return Data(("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<gnc-account-example \(names)>\n<gnc-act:title>\n  Laden &amp; Werkstatt\n</gnc-act:title>"
            + "<gnc-act:short-description>Kurz</gnc-act:short-description><gnc-act:long-description>\n  F\u{FC}r einen\n  kleinen Laden.\n</gnc-act:long-description>"
            + account(1, "Root Account", "ROOT", in: nil) + account(2, "Bank", "ASSET", in: 1, more: "<act:description>Alles Geld</act:description>")
            + account(3, "Girokonto", "BANK", in: 2, code: "12") + account(4, "Aktien", "STOCK", in: 2)
            + account(5, "Sales", "INCOME", in: 1, code: "84", more: mark) + "\n</gnc-account-example>\n").utf8)
    }

    @Test("names stay as they are, with numbers, words and places on the German return")
    func takes() async throws {
        let template = try BookTemplate(file: example, named: "laden.gnucash-xea")
        #expect(template.title == "Laden & Werkstatt" && template.about == "F\u{FC}r einen kleinen Laden.")
        #expect(template.roots.map(\.name) == ["Bank", "Sales"] && template.roots[0].children.map(\.name) == ["Girokonto"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try BookWriter.create(at: url, template: template, currency: .init(code: "EUR", fullName: "EUR", fraction: 100), ids: SystemIDGenerator())
        let store = try BookStore(url: url), top = try await store.accounts()
        func all(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + all($0.children) } }
        let made = all(top).filter { $0.accountType != "ROOT" }
        #expect(made.map(\.name) == ["Bank", "Girokonto", "Sales"] && made.map(\.code) == ["", "12", "84"] && made[0].description == "Alles Geld")
        #expect(try XMLBookDocument.parse(data: Gzip.inflate(Data(contentsOf: url))).taxMarks().values.map(\.code) == ["K81"])
        // They can also come to a book that has some.
        let other = try await store.startingAccounts(of: template)
        #expect(other.allSatisfy(\.isThere) && other.count == 3)
    }

    @Test("they join a book with what belongs to them")
    func joins() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), ids = SystemIDGenerator()
        defer { try? FileManager.default.removeItem(at: url) }
        try BookWriter.create(at: url, template: BookTemplates.personal, ids: ids)
        let store = try BookStore(url: url), template = try BookTemplate(file: example, named: "x")
        #expect(try await store.addStartingAccounts(of: template, [["Sales"]], ids: ids) == 1)
        let sales = try #require(try await store.accounts().flatMap { $0.accountType == "ROOT" ? $0.children : [$0] }.first { $0.name == "Sales" })
        #expect(sales.code == "84")
    }

    @Test("opened as a book, GnuCash would open what comes out")
    func opens() throws {
        let text = String(decoding: try XMLBookDocument.parse(data: example).serialize(), as: UTF8.self)
        #expect(text.contains("<gnc-v2") && !text.contains("gnc-account-example") && !text.contains("gnc-act:title"))
        #expect(try XMLBookDocument.parse(data: Data(text.utf8)).accounts().count == 5)
    }

    @Test("letters of another time are read", arguments: [("ISO-8859-2", String.Encoding.isoLatin2, "\u{160}aty"), ("ISO-8859-9", .windowsCP1254, "\u{15E}apka")])
    func letters(name: String, encoding: String.Encoding, word: String) throws {
        let text = String(decoding: example, as: UTF8.self).replacing("utf-8", with: name).replacing("Girokonto", with: word)
        let file = try #require(text.data(using: encoding))
        #expect(try BookTemplate(file: file, named: "x").roots[0].children.map(\.name) == [word])
    }

    @Test("a whole book gives its accounts, and something else says so")
    func others() throws {
        let books = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books")
        for name in ["accounts-only-desktop.gnucash", "germany-desktop.gnucash", "oracle-mini.sqlite.gnucash"] {
            let template = try BookTemplate(file: Data(contentsOf: books.appendingPathComponent(name)), named: name)
            #expect(!template.roots.isEmpty && template.title == String(name.dropLast(8)))
        }
        #expect(throws: ImportFormatError.self) { try BookTemplate(file: Data("Date,Amount\n".utf8), named: "a.csv") }
        #expect(throws: ImportFormatError.self) { try BookTemplate(file: Data(), named: "") }
    }
}
