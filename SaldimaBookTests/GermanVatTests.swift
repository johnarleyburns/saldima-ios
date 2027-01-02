// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// The numbers and kinds of GnuCash 5.18 are from scripts/german-vat-answers.py. What the form adds up follows the form itself.
@Suite("The German return for value added tax")
struct GermanVatTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    private let ids = SeededIDGenerator(start: 900)

    private struct Maker {
        var accounts: [Account] = [], entries: [StoredTransaction] = []
        let ids: SeededIDGenerator

        mutating func account(_ name: String, _ type: String) -> Guid {
            let id = ids.guid()
            accounts.append(Account(guid: id, name: name, accountType: type, parentGuid: nil, code: "", description: "", hidden: false, placeholder: false))
            return id
        }

        mutating func entry(_ day: String, _ sides: (Guid, Int64)...) throws {
            let splits = try sides.map { StoredSplit(accountGuid: $0.0, value: try Money(num: $0.1, denom: 100), guid: ids.guid(), memo: "") }
            entries.append(StoredTransaction(guid: ids.guid(), date: day, description: "", splits: splits))
        }

        var book: ReportBook { ReportBook(accounts: accounts, transactions: entries) }
    }

    @Test("each number takes what GnuCash writes for it")
    func desktop() throws {
        let answers = try JSONDecoder().decode([String: [String: Int64?]].self, from: Data(contentsOf: Self.root.appendingPathComponent("answers/german-vat.json")))
        var seen: Set<Int> = []
        for (kind, numbers) in answers {
            for case (let number, let value?) in numbers {
                // Not on the form any more.
                guard let line = Int(number).flatMap(VatLine.of) else { #expect(["51", "52", "53"].contains(number)); continue }
                seen.insert(line.id)
                var maker = Maker(ids: ids)
                let bank = maker.account("Bank", "BANK"), one = maker.account("It", kind == "income" ? "INCOME" : "EXPENSE"), cents: Int64 = kind == "income" ? -123_457 : 123_457
                try maker.entry("2026-02-15", (one, cents), (bank, -cents))
                let file = try maker.book.vatReturn([one: line.id], from: "2026-01-01", to: "2026-03-31").xml()
                #expect(file?.contains("<Kennzahl Nr=\"\(number)\">\(value)</Kennzahl>") == true, "\(number)")
            }
        }
        // These came later, or are for information only.
        #expect(Set(VatLine.all.map(\.id)).subtracting(seen) == [87, 90, 50, 37])
    }

    @Test("the form for a quarter, with its sums")
    func form() throws {
        var maker = Maker(ids: ids)
        let bank = maker.account("Bank", "BANK"), sales = maker.account("Erl\u{F6}se 19 %", "INCOME"), books = maker.account("Erl\u{F6}se 7 %", "INCOME"), owed = maker.account("Umsatzsteuer", "LIABILITY")
        let goods = maker.account("Wareneinkauf", "EXPENSE"), input = maker.account("Vorsteuer", "ASSET"), abroad = maker.account("Erwerbe 19 %", "EXPENSE"), service = maker.account("Leistungen 13b", "EXPENSE")
        let reverse = maker.account("Steuer 13b", "LIABILITY"), office = maker.account("Finanzamt", "LIABILITY")
        let marks = [sales: 81, books: 86, owed: 36, input: 66, abroad: 89, service: 46, reverse: 47]
        try maker.entry("2026-01-10", (bank, 119_119), (sales, -100_100), (owed, -19_019))
        try maker.entry("2026-02-10", (bank, 10_700), (books, -10_000), (owed, -700))
        try maker.entry("2026-02-11", (goods, 50_000), (input, 9_500), (bank, -59_500))
        try maker.entry("2026-03-01", (abroad, 20_099), (bank, -20_099))
        try maker.entry("2026-03-02", (service, 10_000), (reverse, -1_900), (bank, -10_000), (input, 1_900))
        // What January came to goes to the tax office's account, and is no tax of this quarter.
        try maker.entry("2026-02-28", (owed, 19_019), (input, -500), (office, -18_519))
        try maker.entry("2026-04-01", (bank, 119), (sales, -100), (owed, -19))
        var found = try maker.book.vatReturn(marks.filter { $0.value != 36 }, settling: [office, owed], from: "2026-01-01", to: "2026-03-31")
        func text(_ number: Int) -> [String?] { let row = found.row(number); return [row?.base.flatMap { try? $0.formatted(fraction: 1) }, row?.tax.flatMap { try? $0.formatted(fraction: 100) }] }
        func sum(_ row: Int) -> String? { found.rows.first { $0.row == row && $0.line == nil }?.tax.flatMap { try? $0.formatted(fraction: 100) } }
        // 1,001.00 at 19 %, and only whole euros of a base count.
        #expect(text(81) == ["1001", "190.19"])
        #expect(text(86) == ["100", "7.00"])
        #expect(text(89) == ["200", "38.00"])
        #expect(text(46) == ["100", nil])
        #expect(text(47) == [nil, "19.00"])
        #expect(text(66) == [nil, "114.00"])
        #expect(sum(37) == "254.19" && sum(45) == "140.19" && sum(48) == "140.19" && sum(50) == "140.19")
        #expect(found.cleared == 1 && found.incomplete.isEmpty && found.period == 41)
        // With the account of the tax itself on the form, the entry that clears it is seen.
        found = try maker.book.vatReturn(marks, settling: [office], from: "2026-02-01", to: "2026-02-28")
        #expect(found.cleared == 1 && text(36) == [nil, "7.00"] && text(66) == [nil, "95.00"] && found.period == 2)
        #expect(found.xml()?.contains("<AnmeldeZeitraum>2</AnmeldeZeitraum>") == true)
        found = try maker.book.vatReturn([service: 46], from: "2026-01-01", to: "2026-12-31")
        #expect(found.incomplete == [46] && found.period == nil && found.xml() == nil)
    }

    @Test("an account keeps its number, and the American return does not see it")
    func marks() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vat-\(UUID().uuidString).gnucash")
        try FileManager.default.copyItem(at: Self.root.appendingPathComponent("books/close-desktop.gnucash"), to: url)
        let store = try BookStore(url: url), before = try await store.taxMarks()
        let account = try #require(try await store.accounts().first).guid
        try await store.setVatMark(81, of: account)
        await store.close()
        let again = try BookStore(url: url)
        #expect(try await again.vatMarks() == [account: 81])
        #expect(try await again.taxMarks() == before.filter { $0.key != account })
        try await again.setVatMark(nil, of: account)
        #expect(try await again.vatMarks().isEmpty)
    }
}
