// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaCore

/// Files the way banks write them. Every name and number is made up.
@Suite("Statement files")
struct StatementFileTests {
    private func read(_ text: String, _ name: String = "a.csv", dayFirst: Bool = false) throws -> StatementFile {
        try StatementFile(Data(text.utf8), named: name, dayFirst: dayFirst)
    }

    private func lines(_ file: StatementFile) throws -> [String] {
        try file.rows.map { "\($0.date) \(try $0.amount.formatted(fraction: 100)) \($0.text)" }
    }

    @Test("whether the day or the month comes first is decided for the whole file")
    func dateOrder() throws {
        let european = "Date,Description,Amount\n03/04/2026,Tea,-4.00\n13/04/2026,Rent,-800.00\n"
        let file = try read(european)
        #expect(try lines(file) == ["2026-04-03 -4.00 Tea", "2026-04-13 -800.00 Rent"] && !file.hasUnclearDates)
        let american = "Date,Description,Amount\n03/04/2026,Tea,-4.00\n03/14/2026,Rent,-800.00\n"
        #expect(try lines(read(american, dayFirst: true)).first == "2026-03-04 -4.00 Tea")
        // Nothing tells, so the phone's own way is used, and it is asked.
        let unclear = "Date,Description,Amount\n03/04/2026,Tea,-4.00\n"
        #expect(try lines(read(unclear, dayFirst: true)) == ["2026-04-03 -4.00 Tea"])
        #expect(try lines(read(unclear)) == ["2026-03-04 -4.00 Tea"] && read(unclear).hasUnclearDates)
        #expect(throws: ImportFormatError.self) { try read("Date,Description,Amount\n13/04/2026,A,-1.00\n04/13/2026,B,-1.00\n") }
        #expect(try !read("Date,Description,Amount\n2026-03-04,Tea,-4.00\n").hasUnclearDates)
        // The year first and then the day, which one line gives away.
        #expect(try lines(read("Date,Description,Amount\n2026/03/04,Tea,-4.00\n2026/31/03,Rent,-800.00\n")) == ["2026-04-03 -4.00 Tea", "2026-03-31 -800.00 Rent"])
    }

    @Test("lines before the headings, two amount columns and a balance")
    func headings() throws {
        let file = try read("""
            Account number;****1234
            Period;01.03.2026 - 31.03.2026

            Datum;Name;Debit;Credit;Balance
            31.03.2026;Harbor GmbH;;1.250,00;1.700,55
            02.03.2026;"Bäcker; Mitte";4,45;;450,55
            """)
        #expect(try lines(file) == ["2026-03-31 1250.00 Harbor GmbH", "2026-03-02 -4.45 Bäcker; Mitte"])
        #expect(file.balance == .init(date: "2026-03-31", amount: try Money.parseExact("1700.55").normalized()))
    }

    @Test("a file without headings is read by what its columns hold")
    func noHeadings() throws {
        let one = try read("\"03/14/2026\",\"-12.50\",\"*\",\"\",\"CORNER SHOP 42\"\n\"03/15/2026\",\"900.00\",\"*\",\"\",\"PAYROLL\"\n")
        #expect(try lines(one) == ["2026-03-14 -12.50 CORNER SHOP 42", "2026-03-15 900.00 PAYROLL"])
        let two = try read("2026-03-14,CORNER SHOP,12.50,,88.00\n2026-03-15,PAYROLL,,900.00,988.00\n")
        #expect(try lines(two) == ["2026-03-14 -12.50 CORNER SHOP", "2026-03-15 900.00 PAYROLL"])
        #expect(throws: ImportFormatError.self) { try read("hello,there\nno,money\n") }
    }

    private let ofx = """
        OFXHEADER:100
        <OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKTRANLIST>
        <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20260314120000[-5:EST]<TRNAMT>-12.50<FITID>1<NAME>CORNER SHOP &amp; CO<MEMO>CORNER SHOP &amp; CO 42 MAIN ST
        <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20260315<TRNAMT>900.00<FITID>2<NAME>PAYROLL
        </BANKTRANLIST><LEDGERBAL><BALAMT>988.00<DTASOF>20260331</LEDGERBAL><AVAILBAL><BALAMT>900.00<DTASOF>20260401</AVAILBAL></STMTRS>
        """

    @Test("OFX brings the balance, and the longer of name and memo")
    func openFormat() throws {
        let file = try read(ofx, "checking.qfx")
        #expect(try lines(file) == ["2026-03-14 -12.50 CORNER SHOP & CO 42 MAIN ST", "2026-03-15 900.00 PAYROLL"])
        #expect(file.balance == .init(date: "2026-03-31", amount: try Money.parseExact("988").normalized()))
        #expect(throws: ImportFormatError.self) { try read(ofx + "<STMTRS></STMTRS>", "two.qfx") }
    }

    @Test("QIF, with Quicken's own dates")
    func quicken() throws {
        let file = try read("!Type:Bank\nD3/ 4'26\nT-4.00\nPTea\n^\nD3/14'26\nT1,900.00\nPSale\n^\n", "a.qif", dayFirst: true)
        #expect(try lines(file) == ["2026-03-04 -4.00 Tea", "2026-03-14 1900.00 Sale"])
    }

    @Test("other alphabets are read, and a PDF is turned away with advice")
    func encodings() throws {
        let text = "Date,Description,Amount\n2026-03-14,Café,-4.00\n"
        let old = try #require(text.data(using: .windowsCP1252)), wide = try #require(text.data(using: .utf16))
        #expect(try StatementFile(old, named: "a.csv", dayFirst: false).rows.first?.text == "Café")
        #expect(try StatementFile(wide, named: "a.csv", dayFirst: false).rows.first?.text == "Café")
        #expect(throws: ImportFormatError.self) { try StatementFile(Data("%PDF-1.7\n".utf8), named: "a.pdf", dayFirst: false) }
    }
}
