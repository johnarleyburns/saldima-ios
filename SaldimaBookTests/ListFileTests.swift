// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Against the files that GnuCash 5.16 wrote for the same books, and what it did with the same lists.
@Suite("Lists as CSV")
struct ListFileTests {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")

    private func book(_ name: String) throws -> BookStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lists-\(UUID().uuidString).gnucash")
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent("books/\(name)-desktop.gnucash"), to: url)
        return try BookStore(url: url)
    }

    private func answer(_ name: String) throws -> [[String]] {
        let table = parseCsvTable(String(decoding: try Data(contentsOf: Self.fixtures.appendingPathComponent("csv/\(name).csv")), as: UTF8.self))
        return [table.header] + table.rows
    }

    private func rows(_ text: String) -> [[String]] {
        let table = parseCsvTable(text)
        return [table.header] + table.rows
    }

    @Test("all accounts, field by field", arguments: ["currency", "everything"])
    func tree(_ name: String) async throws {
        let store = try book(name), mine = try await store.csv(.accounts), theirs = try answer(name + "-tree")
        #expect(rows(mine.text) == theirs && mine.count == theirs.count - 1)
    }

    /// "02/03/26" and "50000." are the same day and number, written another way.
    @Test("all entries", arguments: ["currency-entries", "currency-simple", "everything-entries", "everything-simple"])
    func entries(_ name: String) async throws {
        let isLong = name.hasSuffix("entries"), store = try book(String(name.split(separator: "-")[0]))
        let mine = rows(try await store.csv(isLong ? .entries : .shortEntries).text), theirs = try answer(name), head = try #require(theirs.first)
        #expect(mine.first == head && mine.count == theirs.count)
        func tidy(_ row: [String]) -> [String] {
            zip(head, row).map { column, cell in
                switch column {
                case "Date", "Reconcile Date": StatementFile.date(cell, dayFirst: false) ?? ""
                case "Amount Num.", "Value Num.": Csv.number(InvoiceFile.number(cell) ?? .zero)
                case "Amount With Sym", "Value With Sym", "Rate/Price": ""
                default: cell
                }
            }
        }
        #expect(mine.dropFirst().map(tidy) == theirs.dropFirst().map(tidy))
        let rate = try #require(head.firstIndex(of: "Rate/Price"))
        for (own, other) in zip(mine, theirs).dropFirst() where !other[rate].contains("+") { #expect(InvoiceFile.number(own[rate])?.normalized() == InvoiceFile.number(other[rate])?.normalized()) }
    }

    @Test("only some days")
    func days() async throws {
        let store = try book("currency"), some = try await store.csv(.entries, from: "2026-02-01", to: "2026-03-01")
        #expect(some.count == 3 && !some.text.contains("Yen bought") && some.text.contains(",3.25593\n"))
    }

    @Test("accounts come in the way GnuCash takes them")
    func accounts() async throws {
        let store = try book("everything"), ids = SeededIDGenerator(start: 900)
        let list = Data("""
            Type,Full Account Name,Account Name,Account Code,Description,Account Color,Notes,Symbol,Namespace,Hidden,Tax Info,Placeholder
            BANK,Assets:Bank,Bank,1111,New words,"rgb(9,8,7)",A note,USD,CURRENCY,T,F,T
            EXPENSE,Paper,Paper,,,,,EUR,CURRENCY,F,F,F
            BANK,Assets:Savings,Savings,1200,Saved,,,USD,CURRENCY,F,T,F
            EXPENSE,Nowhere:Lost,Lost,,,,,USD,CURRENCY,F,F,F
            STOCK,Assets:Acme,Acme,,,,,ACME,OTHER,F,F,F
            WRONG,Assets:Odd,Odd,,,,,USD,CURRENCY,F,F,F
            EXPENSE,Travel,Travel,,,Not Set,,USD,CURRENCY,F,F,F
            EXPENSE,Travel:Rail,Different,,,,,USD,CURRENCY,F,F,F
            EXPENSE,Travel:Rail,Rail,,,,,EUR,CURRENCY,T,F,F
            """.utf8)
        let before = try await store.csv(.accounts).text, trial = try await store.take(.accounts, list, isTrial: true, ids: ids)
        #expect(trial.rows.map(\.fate) == [.changed, .same, .new, .new, .unusable, .unusable, .new, .unusable, .new])
        #expect(try await store.csv(.accounts).text == before)
        #expect(try await store.take(.accounts, list, isTrial: false, ids: ids).rows.map(\.fate) == trial.rows.map(\.fate))
        let lines = Set(try await store.csv(.accounts).text.split(separator: "\n").map(String.init))
        // The switches of one that was there stay.
        #expect(lines.contains("BANK,Assets:Bank,Bank,1111,New words,\"rgb(9,8,7)\",A note,USD,CURRENCY,F,F,F"))
        #expect(lines.contains("BANK,Assets:Savings,Savings,1200,Saved,,,USD,CURRENCY,F,F,F") && lines.contains("EXPENSE,Lost,Lost,,,,,USD,CURRENCY,F,F,F"))
        #expect(lines.contains("EXPENSE,Travel:Rail,Rail,,,,,EUR,CURRENCY,T,F,F"))
        #expect(try await store.take(.accounts, list, isTrial: true, ids: ids).rows.prefix(3).allSatisfy { $0.fate == .same })
        // GnuCash 5.16 takes a code of its own from such a line, and lets the rest be.
        let blank = Data("Type,Full Account Name,Account Name,Account Code,Description,Account Color,Notes\nBANK,Assets:Bank,Bank,77,,,\n".utf8)
        #expect(try await store.take(.accounts, blank, isTrial: false, ids: ids).rows.map(\.fate) == [.changed])
        #expect(try await store.csv(.accounts).text.contains("BANK,Assets:Bank,Bank,77,New words,\"rgb(9,8,7)\",A note,USD"))
    }

    @Test("a book's own list comes back unchanged, and makes the same accounts in an empty one")
    func roundTrip() async throws {
        let store = try book("currency"), text = try await store.csv(.accounts).text, ids = SeededIDGenerator(start: 50)
        #expect(try await store.take(.accounts, Data(text.utf8), isTrial: true, ids: ids).rows.allSatisfy { $0.fate == .same })
        let other = try book("everything")
        for (code, name) in [("ACME", "Acme"), ("FUND", "Fund")] { try await other.saveSecurity(nil, as: .init(ref: .init(space: "INVENTED", id: code), name: name)) }
        #expect(try await other.take(.accounts, Data(text.utf8), isTrial: false, ids: ids).rows.allSatisfy { $0.fate != .unusable })
        let mine = Set(rows(try await other.csv(.accounts).text).map { $0.prefix(9) }), wanted = rows(text).map { $0.prefix(9) }
        #expect(wanted.filter { $0[1] != "Assets" && $0[1] != "Assets:Bank" }.allSatisfy(mine.contains))
    }

    @Test("a file with accounts only, from here and from GnuCash, is a book with the same accounts")
    func accountsOnly() async throws {
        let store = try book("everything"), whole = try await store.csv(.accounts), file = try await store.accountsOnly(ids: SystemIDGenerator())
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("accounts-\(UUID().uuidString).gnucash")
        defer { try? FileManager.default.removeItem(at: place) }
        try file.write(to: place)
        for made in [try BookStore(url: place), try book("accounts-only")] {
            #expect(try await made.csv(.accounts).text == whole.text)
            #expect(try await made.transactions().isEmpty)
            #expect(try await made.documents().isEmpty)
            await made.close()
        }
        #expect(!String(decoding: file, as: UTF8.self).contains("GncInvoice"))
    }

    @Test("prices, with and without headings")
    func prices() async throws {
        let store = try book("currency"), ids = SeededIDGenerator(start: 70), count = try await store.prices().count
        let named = Data("Date;Symbol;Namespace;Price;Currency\n21/11/2026;ACME;INVENTED;141,50;USD\n22/11/2026;ACME;;142;USD\n22/11/2026;NONE;;1;USD\nsoon;ACME;;1;USD\n23/11/2026;EUR;CURRENCY;1,1911;USD\n23/11/2026;ACME;;-3;USD\n".utf8)
        let first = try await store.take(.prices, named, isTrial: false, ids: ids)
        #expect(first.rows.map(\.fate) == [.new, .new, .unusable, .unusable, .new, .unusable] && !first.asksForDates && !first.asksForUnit)
        #expect(try await store.prices().count == count + 3)
        #expect(try await store.prices().contains { $0.commodity.id == "EUR" && $0.date.hasPrefix("2026-11-23") && $0.value.normalized() == (try? Money(num: 11911, denom: 10000)) })
        #expect(try await store.take(.prices, named, isTrial: true, ids: ids).rows[0].fate == .same)
        // The two examples that GnuCash itself gives, without headings.
        let bare = Data("\"INVENTED\",\"ACME\",\"21/11/2026\",5.345,\"USD\"\n".utf8)
        #expect(try await store.take(.prices, bare, isTrial: true, ids: ids).rows[0].fate == .unusable)
        #expect(try await store.take(.prices, bare, .init(replacesPrices: true), isTrial: true, ids: ids).rows[0].fate == .changed)
        #expect(try await store.take(.prices, Data("CURRENCY;GBP;2026-11-21;1.56;USD\n".utf8), isTrial: true, ids: ids).rows.map(\.title) == ["GBP  2026-11-21"])
        // Only days and amounts.
        let short = Data("2026-10-01,120\n2026-10-02,121.5\n".utf8), asked = try await store.take(.prices, short, isTrial: true, ids: ids)
        #expect(asked.asksForUnit && asked.rows.allSatisfy { $0.fate == .unusable })
        #expect(try await store.take(.prices, short, .init(unit: .init(space: "INVENTED", id: "FUND")), isTrial: true, ids: ids).rows.allSatisfy { $0.fate == .new })
        #expect(try await store.take(.prices, Data("date,price\n03/04/2026,120\n".utf8), isTrial: true, ids: ids).asksForDates)
        await #expect(throws: ImportFormatError.self) { try await store.take(.prices, Data("a,b\nc,d\n".utf8), isTrial: true, ids: ids) }
    }

    @Test("customers with GnuCash's columns, and with headings")
    func partners() async throws {
        let store = try book("everything"), ids = SeededIDGenerator(start: 80)
        let list = Data("""
            ,Newcomer Ltd,Ann New,1 Road,Town,,,123,456,ann@new.example,A note,Ship Ann,2 Quay,Port,,,789,790,ship@new.example
            000001,Changed Co,,9 New Road,,,,,,,,,,,,,,,
            000077,No Address,Bob,,,,,,,,,,,,,,,,
            000078,,Only Name,5 Lane,,,,,,,,,,,,,,,
            000079,,,7 Lane,,,,,,,,,,,,,,,
            """.utf8)
        #expect(try await store.take(.customers, list, isTrial: false, ids: ids).rows.map(\.fate) == [.new, .new, .new, .new, .unusable])
        var all = try await store.partners(.invoice)
        let new = try #require(all.first { $0.fields.name == "Newcomer Ltd" })
        #expect(new.fields.contact == "Ann New" && new.fields.address.prefix(2) == ["1 Road", "Town"] && new.fields.phone == "123" && new.fields.notes == "A note")
        #expect(all.first { $0.number == "000078" }?.fields.name == "Only Name" && !new.number.isEmpty && Set(all.map(\.number)).count == all.count)
        // The same file again changes nothing.
        #expect(try await store.take(.customers, list, isTrial: true, ids: ids).rows.prefix(4).allSatisfy { $0.fate == .same })
        let short = Data("Number,Company,Email\n000077,No Address,bob@new.example\n".utf8)
        #expect(try await store.take(.customers, short, isTrial: false, ids: ids).rows.map(\.fate) == [.changed])
        all = try await store.partners(.invoice)
        // What the file has no column for stays.
        #expect(all.first { $0.number == "000077" }?.fields.contact == "Bob" && all.first { $0.number == "000077" }?.fields.email == "bob@new.example")
        #expect(try await store.take(.vendors, short, isTrial: false, ids: ids).rows.map(\.fate) == [.new])
    }

    @Test("a formula is kept from being one, and comes back as it was")
    func formulas() {
        #expect(Csv.field("=1+1") == "\"'=1+1\"" && Csv.plain("'=1+1") == "=1+1" && Csv.plain("'tis") == "'tis" && Csv.field("a;b") == "\"a;b\"")
        #expect(Csv.number(try! Money(num: 5, denom: 4)) == "1.25" && Csv.number(try! Money(num: 5, denom: 1), coins: 100) == "5.00")
    }
}
