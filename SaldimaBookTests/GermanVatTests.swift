// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

@Suite("The German advance return for value added tax")
struct GermanVatTests {
    private struct Answer: Decodable {
        let from: String, to: String
        let accounts: [String: String]
        let fields: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func open() throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/germany-desktop.gnucash")) }

    /// Its report has only income and expenses, and its file one line for each account, with what is bought below zero.
    @Test("the accounts and the fields of GnuCash's German tax report")
    func desktop() async throws {
        let answers = try JSONDecoder().decode([Answer].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/germany.json")))
        #expect(answers.count == 6)
        let store = try open(), names = try await store.reportBook().names()
        for answer in answers {
            let found = try await store.germanVat(from: answer.from, to: answer.to)
            var own: [String: String] = [:], sums: [String: Int64] = [:]
            for row in found.rows where row.field.isBase || row.field.kind == .note {
                for (account, amount) in row.accounts where answer.accounts[names[account] ?? ""] != nil { own[names[account] ?? ""] = try amount.formatted(fraction: 100) }
            }
            #expect(own == answer.accounts.filter { $0.value != "0.00" }, "\(answer.from)")
            for field in answer.fields { sums[field[0], default: 0] += abs(Int64(field[1]) ?? 0) }
            for row in found.rows where row.field.isBase {
                // The cents of two accounts can be a whole euro.
                #expect((row.amount.num - (sums[row.field.number] ?? -9)) <= Int64(row.accounts.count - 1), "\(answer.from) \(row.field.number)")
            }
            #expect(Set(sums.filter { $0.value != 0 }.keys) == Set(found.rows.filter { $0.field.isBase }.map(\.field.number)))
        }
        await store.close()
    }

    @Test("January, with the tax and what is left to pay")
    func january() async throws {
        let store = try open(), found = try await store.germanVat(from: "2026-01-01", to: "2026-01-31")
        func text(_ money: Money?) -> String { money.flatMap { try? $0.formatted(fraction: 100) } ?? "-" }
        #expect(found.rows.map { "\($0.field.number) \(text($0.amount)) \(text($0.tax))" } == [
            "81 1041.00 197.79", "86 100.00 7.00", "35 100.00 10.50", "43 700.00 -", "89 300.00 57.00", "84 100.00 19.00", "66 38.70 -", "61 57.19 -",
        ])
        #expect(text(found.tax) == "291.29" && text(found.input) == "95.89" && text(found.due) == "195.40" && found.period == 1)
        let xml = try #require(try found.xml())
        #expect(xml.contains("<Kennzahl Nr=\"81\">1041</Kennzahl>") && xml.contains("<Kennzahl Nr=\"36\">10.50</Kennzahl>") && xml.contains("<Kennzahl Nr=\"66\">38.70</Kennzahl>"))
        // The tax of January that was paid in February takes nothing back.
        let february = try await store.germanVat(from: "2026-02-01", to: "2026-02-28")
        #expect(february.rows.map(\.field.number) == ["81"] && text(february.due) == "1.90")
        #expect(try await store.germanVat(from: "2026-04-01", to: "2026-06-30").period == 42)
        let odd = try await store.germanVat(from: "2026-01-01", to: "2026-02-28")
        let nothing = try odd.xml()
        #expect(odd.period == nil && nothing == nil)
        await store.close()
    }

    @Test("names of accounts say where they belong", arguments: [
        ("Umsatzerlöse 19 %", "INCOME", "81"), ("Erlöse 7% USt", "INCOME", "86"), ("Steuerfreie innergemeinschaftliche Lieferungen", "INCOME", "41"), ("Erlöse Ausfuhr Drittland", "INCOME", "43"),
        ("Umsatzerlöse", "INCOME", ""), ("Zinserträge", "INCOME", ""), ("Abziehbare Vorsteuer 19 %", "ASSET", "66"), ("Abziehbare Vorsteuer aus innergemeinschaftlichem Erwerb", "ASSET", "61"),
        ("Abziehbare Vorsteuer nach § 13b UStG", "ASSET", "67"), ("Einfuhrumsatzsteuer", "ASSET", "62"), ("Umsatzsteuervorauszahlungen 1/11", "LIABILITY", "39"), ("Innergemeinschaftlicher Erwerb 7 %", "EXPENSE", "93"),
        ("Innergemeinschaftlicher Erwerb 17 %", "EXPENSE", "89"), ("Leistungen nach § 13b", "EXPENSE", "84"), ("Miete", "EXPENSE", ""), ("Bank", "BANK", ""),
    ])
    func names(_ name: String, _ type: String, _ number: String) { #expect(VatField.guess(name, type)?.number ?? "" == number) }

    @Test("a mark is written as GnuCash writes it")
    func marks() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vat-\(UUID().uuidString).gnucash")
        try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/germany-desktop.gnucash")).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url), marks = try await store.taxMarks(), one = try #require(marks.first { $0.value.code == "K81" })
        try await store.setTaxMark(TaxMark(code: "K86"), of: one.key)
        await store.close()
        let again = try BookStore(url: url)
        #expect(try await again.taxMarks()[one.key]?.code == "K86")
        await again.close()
        #expect(Set(VatField.all.map(\.number)).count == VatField.all.count && VatField.of("K36")?.kind == .tax && VatField.of("293") == nil)
    }
}
