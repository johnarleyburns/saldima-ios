// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 said in its Tax Schedule Report, and wrote into its TXF files, from scripts/schedule-answers.py.
@Suite("The American tax return")
struct TaxScheduleTests {
    private struct Case: Decodable {
        struct Code: Decodable {
            struct Sheet: Decodable {
                let account: String
                let rows: [[String]]
                let total: String
                let item: Int?
                let payer: String?
            }
            let code: String
            let copy: Int
            let total: String
            let accounts: [Sheet]
        }
        enum Option: Decodable {
            case text(String), flag(Bool), names([String])
            init(from decoder: any Decoder) throws {
                let one = try decoder.singleValueContainer()
                if let flag = try? one.decode(Bool.self) { self = .flag(flag) } else if let text = try? one.decode(String.self) { self = .text(text) } else { self = .names(try one.decode([String].self)) }
            }
            var text: String { if case .text(let text) = self { text } else { "" } }
            var isOn: Bool { if case .flag(true) = self { true } else { false } }
        }
        let options: [String: Option]
        let troubles: [[String?]]
        let codes: [Code]
        let txf: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let url = root.appendingPathComponent("Fixtures/books/tax-desktop.gnucash")

    private func text(_ money: Money) throws -> String { try money.formatted(fraction: 100) }

    private func day(_ said: String) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], parts = said.split(separator: "-").map(String.init)
        let month = (months.firstIndex(of: parts[1]) ?? 0) + 1
        return "\(parts[0])-\(month < 10 ? "0" : "")\(month)-\(parts[2])"
    }

    @Test("every line, payment and record is what GnuCash says")
    func answers() async throws {
        let store = try BookStore(url: Self.url), book = try await store.reportBook()
        let paths = book.paths(separator: "."), marks = try await store.taxMarks(), filer = try await store.taxFiler()
        let details = try await store.transactionDetails(in: Set(paths.keys))
        await store.close()
        #expect(filer == TaxFiler(name: "Pat Example", kind: "F1040"))
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/tax-schedules.json")))
        #expect(cases.count == 18)
        for one in cases {
            var options = TaxScheduleOptions()
            options.movesEstimates = one.options["Display/Do not use special date processing"]?.isOn != true
            options.showsUnused = one.options["Display/Suppress $0.00 values"]?.isOn != true
            if case .names(let names) = one.options["Accounts/Select Accounts (none = all)"] {
                options.accounts = Set(paths.filter { path in names.contains { path.value == $0 || path.value.hasSuffix("." + $0) } }.keys)
            }
            let from = one.options["General/From"]?.text ?? "", to = one.options["General/To"]?.text ?? "", about: Comment = "\(from) \(to) \(one.options.keys.sorted())"
            let found = try book.taxSchedule(marks, for: filer, from: from, to: to, options, details: details)

            let mine: [String] = found.troubles.map { (paths[$0.account] ?? "") + " " + $0.code }
            let theirs: [String] = one.troubles.map { ($0[0] ?? "") + " " + ($0[1] ?? "") }
            #expect(mine.sorted() == theirs.sorted(), about)
            func key(_ code: String, _ copy: Int) -> String { "\(code)/\(copy)" }
            #expect(found.lines.map { key($0.code, $0.copy) }.sorted() == one.codes.map { key($0.code, $0.copy) }.sorted(), about)
            for line in found.lines {
                let code = try #require(one.codes.first { $0.code == line.code && $0.copy == line.copy })
                #expect(try text(line.total) == code.total, "\(from) \(line.code)")
                let sheets = line.payers.flatMap { payer in payer.sheets.map { (number: payer.number, payer: payer.name, sheet: $0) } }
                #expect(sheets.map { paths[$0.sheet.account] ?? "" } == code.accounts.map(\.account), "\(from) \(line.code)")
                for (mine, theirs) in zip(sheets, code.accounts) {
                    // The state of a payment stands only in the file.
                    #expect((mine.payer == theirs.payer || line.code == "522") && (theirs.item ?? 1) == mine.number, "\(from) \(line.code)")
                    #expect(try text(mine.sheet.total) == theirs.total, "\(from) \(line.code)")
                    let rows = try mine.sheet.rows.map { row -> [String] in
                        let other = row.others.count > 1 ? "Split Transaction" : row.others.first.flatMap { paths[$0] } ?? ""
                        return [row.day, row.number, row.description, row.memo, other, try text(row.amount)]
                    }
                    // The notes, the action and the memo stand in one cell: "notes/action:memo".
                    let said = theirs.rows.map { row -> [String] in
                        let memo = row[3].contains("/") ? row[3].split(separator: ":").last.map(String.init) ?? "" : ""
                        return [day(row[0]), row[1], row[2], memo, row[4], row[5]]
                    }
                    #expect(rows == said, "\(from) \(line.code)")
                }
            }

            // It writes sales of securities without any amount, which no program can use.
            let file = try found.txf(program: "Test", on: "2027-01-31") ?? ""
            let pieces: [String] = file.components(separatedBy: "\r\n^\r\n").dropFirst().filter { !$0.isEmpty }
            let records: [[String]] = pieces.map { $0.components(separatedBy: "\r\n").filter { !$0.hasPrefix("X") } }
            func sorted(_ records: [[String]]) -> [String] { records.map { $0.joined(separator: " ") }.sorted() }
            #expect(sorted(records) == sorted(one.txf.filter { !$0.contains("N323") }), about)
        }
    }

    @Test("the file begins as the format wants it, and holds only plain letters")
    func file() async throws {
        let store = try BookStore(url: Self.url), book = try await store.reportBook(), marks = try await store.taxMarks()
        await store.close()
        let year = try book.taxSchedule(marks, for: TaxFiler(kind: TaxFiler.person), from: "2026-01-01", to: "2026-12-31")
        let file = try #require(try year.txf(program: "Saldima 1.0", on: "2027-01-31"))
        #expect(file.hasPrefix("V042\r\nASaldima 1.0\r\nD01/31/2027\r\n^\r\nTD\r\n") && file.hasSuffix("\r\n^\r\n"))
        #expect(file.contains("TD\r\nN304\r\nC1\r\nL1\r\n$-250.00\r\nX01/01/2026 Ads\r\n^"))
        #expect(file.unicodeScalars.allSatisfy { $0.value < 127 })
        #expect(year.untold.map(\.code) == ["323"])
        #expect(try book.taxSchedule(marks, for: TaxFiler(kind: "Other"), from: "2026-01-01", to: "2026-12-31").lines.isEmpty)
        #expect(try book.taxSchedule(marks, for: TaxFiler(kind: TaxFiler.person), from: "2020-01-01", to: "2020-12-31").txf(program: "", on: "2027-01-31") == nil)
    }

    @Test("marks are kept the way GnuCash keeps them")
    func marks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tax-\(ProcessInfo.processInfo.globallyUniqueString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("book.gnucash")
        try FileManager.default.copyItem(at: Self.url, to: url)
        let store = try BookStore(url: url), before = try await store.taxMarks()
        #expect(before.count == 29)
        for account in before.keys { try await store.setTaxMark(nil, of: account) }
        #expect(try await store.taxMarks().isEmpty)
        for (account, mark) in before { try await store.setTaxMark(mark, of: account) }
        try await store.setTaxFiler(TaxFiler())
        #expect(try await store.taxFiler() == TaxFiler())
        try await store.setTaxFiler(TaxFiler(name: "Pat & Kim", kind: "F1065"))
        await store.close()
        let again = try BookStore(url: url)
        #expect(try await again.taxMarks() == before)
        #expect(try await again.taxFiler() == TaxFiler(name: "Pat & Kim", kind: "F1065"))
        await again.close()
    }

    @Test("the lines of the return")
    func lines() throws {
        #expect(TaxLine.all.count == 331 && Set(TaxLine.all.map(\.code)).count == 331)
        let ads = try #require(TaxLine.of(304))
        #expect(ads.name == "Advertising" && ads.form == "Schedule C" && ads.hasCopies && ads.takesExpenses && !ads.takesIncome && !ads.takesPayer)
        let interest = try #require(TaxLine.of(287))
        #expect(interest.form == "Schedule B" && !interest.hasCopies && interest.takesIncome && interest.takesPayer)
        #expect(TaxLine.of(304, for: "F1120") == nil && TaxLine.of(304, for: "")?.code == 304 && TaxLine.of(1003, for: "F1040") == nil)
        #expect(TaxLine.of(521)?.record == .payment && TaxLine.of(323)?.record == .sale)
    }
}
