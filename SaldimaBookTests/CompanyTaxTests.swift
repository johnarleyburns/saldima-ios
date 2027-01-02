// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.18 said about three companies, from scripts/business-schedule-answers.py.
@Suite("The tax return of a company")
struct CompanyTaxTests {
    private struct Answers: Decodable {
        struct Case: Decodable {
            struct Code: Decodable {
                struct Account: Decodable { let account: String, rows: [String], before: String? }
                let code: String, accounts: [Account], total: String
            }
            let form: String, year: Int, wrong: [String], codes: [Code], txf: [[String]]
        }
        struct Usable: Decodable { let form: String, kind: String, codes: [String] }
        let cases: [Case], usable: [Usable]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    private func answers() throws -> Answers { try JSONDecoder().decode(Answers.self, from: Data(contentsOf: Self.root.appendingPathComponent("answers/business-schedules.json"))) }

    @Test("every line, balance and sum, and the file for tax programs")
    func pages() async throws {
        let cases = try answers().cases
        #expect(cases.count == 6)
        for one in cases {
            let store = try BookStore(url: Self.root.appendingPathComponent("books/tax-\(one.form).gnucash")), book = try await store.reportBook(), names = book.names()
            let found = try book.taxSchedule(try await store.taxMarks(), for: try await store.taxFiler(), from: "\(one.year)-01-01", to: "\(one.year)-12-31", details: [:])
            await store.close()
            func text(_ money: Money) -> String { (try? money.formatted(fraction: 100)) ?? "?" }
            #expect(found.troubles.map { names[$0.account] } == one.wrong)
            #expect(Set(found.lines.map(\.code)) == Set(one.codes.map(\.code)))
            for code in one.codes {
                let line = try #require(found.lines.first { $0.code == code.code }), sheets = line.payers.flatMap(\.sheets)
                #expect(text(line.total) == code.total, "\(one.form) \(one.year) \(code.code)")
                #expect(sheets.map { names[$0.account] } == code.accounts.map(\.account))
                #expect(sheets.map { $0.rows.map { text($0.amount) } } == code.accounts.map(\.rows))
                #expect(sheets.map { $0.before.map(text) } == code.accounts.map(\.before))
            }
            let records = try #require(try found.txf(program: "Test", on: "2027-01-02")).components(separatedBy: "\r\n^\r\n").dropFirst().map { $0.components(separatedBy: "\r\n").filter { !$0.hasPrefix("X") } }
            #expect(Set(records.filter { $0 != [""] }) == Set(one.txf))
        }
    }

    /// An account that does not fit is told as wrong by GnuCash, and the report leaves it out.
    @Test("each line takes the accounts that GnuCash lets go there")
    func usable() throws {
        let parts: [String: ReportPart] = ["INCOME": .income, "EXPENSE": .expenses, "ASSET": .assets, "LIABILITY": .liabilities, "EQUITY": .equity]
        for one in try answers().usable {
            let part = try #require(parts[one.kind])
            #expect(Set(TaxLine.lines(for: one.form).filter { $0.takes(part) }.map { String($0.code) }) == Set(one.codes), "\(one.form) \(one.kind)")
        }
        #expect(TaxLine.lines(for: "F1120").count == 85 && TaxLine.lines(for: "F1120S").count == 126 && TaxLine.lines(for: "F1065").count == 123)
        let all = TaxLine.all + ["F1120", "F1120S", "F1065"].flatMap(TaxLine.lines(for:))
        #expect(Set(all.map(\.code)).count == all.count)
    }
}
