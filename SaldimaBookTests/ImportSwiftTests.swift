// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `Fixtures/statements` was read with AqBanking 6.9.2, too, which is what GnuCash uses: the days, the signs and the texts are the same.
@Suite("Statements in MT940 and CAMT")
struct ImportSwiftTests {
    private func file(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/statements/\(name)"))
    }

    private func lines(_ file: StatementFile) throws -> [String] { try file.rows.map { "\($0.date) \(try $0.amount.formatted(fraction: 100)) \($0.text)" } }
    private func text(_ balance: StatementFile.Balance?) throws -> String? { try balance.map { "\($0.date) \(try $0.amount.formatted(fraction: 100))" } }

    @Test("a German bank: two days, SEPA words, a payment that came back, the old alphabet")
    func german() throws {
        // Whatever it is called.
        for name in ["german.sta", "x.csv"] {
            let found = try StatementFile(file("german.sta"), named: name, dayFirst: false)
            #expect(try lines(found) == [
                "2025-12-30 -45.90 R\u{D6}STEREI ALTER HAFEN GMBH & CO KG Kaffeebohnen Dezember und Filter", "2025-12-31 1250.00 ERIKA BEISPIEL Rechnung 1001 vom 12.12.2025",
                "2026-01-02 -300.50 WOHNEN AM PARK Miete Januar", "2026-01-02 45.90 R\u{D6}STEREI ALTER HAFEN GMBH zurueck",
            ])
            #expect(try text(found.opening) == "2025-12-30 1000.00" && text(found.balance) == "2026-01-02 1949.50" && found.warnings.isEmpty && !found.hasUnclearDates)
        }
    }

    @Test("a Dutch bank: named fields, broken lines, an overdrawn account")
    func dutch() throws {
        let found = try StatementFile(file("dutch.940"), named: "dutch.940", dayFirst: false)
        #expect(try lines(found) == ["2026-01-05 -12.34 BAKKERIJ DE MOLEN Brood en koekjes week 1", "2026-01-05 100.00 J. Voorbeeld Terug van etentje"])
        #expect(try text(found.opening) == "2026-01-04 -10.00" && text(found.balance) == "2026-01-05 77.66")
    }

    @Test("a Swiss bank: several customers in one entry, and one that is only announced")
    func swiss() throws {
        let found = try StatementFile(file("swiss.xml"), named: "swiss.xml", dayFirst: false)
        #expect(try lines(found) == [
            "2026-01-05 -150.45 Papeterie & Co Toner, 2 St\u{FC}ck", "2026-01-05 200.00 Anna Muster RF18539007547034", "2026-01-05 300.00 Beat Beispiel Rechnung 12",
            "2026-01-06 -30.00 Kontof\u{FC}hrung",
        ])
        #expect(try text(found.opening) == "2026-01-05 5000.00" && text(found.balance) == "2026-01-06 5319.55" && found.warnings.count == 1)
    }

    /// The balance before and all lines are the balance after.
    @Test("every file adds up", arguments: ["german.sta", "dutch.940", "swiss.xml"])
    func sums(_ name: String) throws {
        let found = try StatementFile(file(name), named: name, dayFirst: true)
        let sum = try found.rows.reduce(try #require(found.opening).amount) { try Money.add($0, $1.amount) }
        #expect(sum.normalized() == found.balance?.amount.normalized())
    }

    @Test("other ways of writing it")
    func odd() throws {
        func rows(_ entry: String, _ info: String = "") throws -> [String] {
            try lines(StatementFile(Data(":20:A\n:25:1\n\(entry)\n\(info.isEmpty ? "" : ":86:\(info)\n")-\n".utf8), named: "a", dayFirst: false))
        }
        // Without a day of booking, with the letter of the currency, and booked in the old year.
        #expect(try rows(":61:260105DR1234,5NCHK42//B7", "Plain words\nin two lines") == ["2026-01-05 -1234.50 Plain words in two lines"])
        #expect(try rows(":61:2601021231RC10,NMSCX\nOnly here") == ["2025-12-31 -10.00 Only here"])
        #expect(try rows(":61:2512310102C10,NMSCX", "105?20EREF+1?21KREF+2") == ["2026-01-02 10.00 EREF+1 KREF+2"])
        // The Polish write other signs between the fields.
        #expect(try rows(":61:260105C10,NTRFX", "020<00PRZELEW<20Faktura 7<32JAN PRZYKLAD") == ["2026-01-05 10.00 JAN PRZYKLAD Faktura 7"])
        #expect(try StatementFile(Data(":20:A\n:25:1\n:61:2601050105XX1,NTRF\n:61:2601050105C1,NTRF\n".utf8), named: "a", dayFirst: false).warnings.count == 1)
        for wrong in [":20:A\n:25:1\n:60F:C260105EUR1,00\n:62F:C260105EUR1,00\n-\n", ":20:A\n:25:1\n:61:260105C1,NTRF\n-\n:20:A\n:25:2\n:61:260105C1,NTRF\n-\n", "<Document><BkToCstmrStmt><Stmt>"] {
            #expect(throws: ImportFormatError.self) { try StatementFile(Data(wrong.utf8), named: "a", dayFirst: false) }
        }
    }

    @Test("many days in one archive")
    func archive() throws {
        let zip = ZipArchiveWriter().build([.init(name: "b/2.xml", data: Data("two".utf8)), .init(name: "a/1.xml", data: Data("one".utf8)), .init(name: "__MACOSX/x", data: Data("no".utf8))])
        let found = StatementFile.files(in: zip, named: "all.zip")
        #expect(found.map(\.name) == ["1.xml", "2.xml"] && found.map(\.data) == [Data("one".utf8), Data("two".utf8)])
        #expect(StatementFile.files(in: Data("Hello".utf8), named: "a.csv").map(\.name) == ["a.csv"])
    }
}
