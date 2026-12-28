// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Every cell that GnuCash 5.16 drew in its Transaction Breakdown Report, from scripts/breakdown-answers.py.
@Suite("What the transactions of an account touch")
struct BreakdownReportTests {
    private struct Case: Decodable {
        let book: String
        let options: [String: String]
        let rows: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func dollars(_ money: Money?) throws -> String {
        guard let money else { return "" }
        let text = try money.formatted(fraction: 100), isNegative = text.hasPrefix("-"), parts = (isNegative ? text.dropFirst() : text[...]).split(separator: ".")
        var whole = String(parts[0]), groups: [String] = []
        while whole.count > 3 {
            groups.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(3)
        }
        return (isNegative ? "-$" : "$") + ([whole] + groups).joined(separator: ",") + "." + parts[1]
    }

    @Test("each cell is what GnuCash draws", arguments: ["reports-desktop", "ledger-desktop"])
    func cells(name: String) async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(name).gnucash")), book = try await store.reportBook()
        let paths = book.paths(), details = try await store.transactionDetails(in: Set(paths.keys))
        await store.close()
        let all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/breakdowns.json")))
        let cases = all.filter { $0.book == name }
        #expect(cases.count >= 60)
        for one in cases {
            func text(_ key: String) -> String { one.options["General/" + key] ?? "" }
            let account = try #require(paths.first { $0.value.split(separator: ":").last.map(String.init) == String(text("Account").dropFirst()) }?.key, "\(text("Account"))")
            let limit = Int(text("Limit for number of columns").prefix { $0 != "." }) ?? 10
            let found: Breakdown
            do {
                found = try book.breakdown(
                    of: account, from: text("Start Date"), to: text("End Date"), words: text("Description Filter"), mostColumns: limit, details: details)
            } catch ReportError.tooManyColumns {
                #expect(one.rows.isEmpty, "\(one.options)")
                continue
            }
            guard !one.rows.isEmpty else {
                #expect(found.rows.isEmpty, "\(one.options)")
                continue
            }
            // The names stand above each other, one line for each level.
            let levels = try #require(one.rows.firstIndex { $0[0].contains("/") }), width = one.rows[0].count
            let titles = (3..<width).map { column in (0..<levels).map { one.rows[$0][column] }.filter { !$0.isEmpty }.joined(separator: ":") }
            #expect(found.accounts.map { paths[$0] ?? "" } == titles, "\(one.options)")
            let mine = try found.rows.map { row in
                ["\(row.day.dropFirst(5).prefix(2))/\(row.day.suffix(2))/\(row.day.dropFirst(2).prefix(2))", row.number, row.description] + (try row.amounts.map(dollars))
            }
            #expect(mine == Array(one.rows[levels..<(one.rows.count - 1)]), "\(one.options)")
            #expect(try found.totals.map(dollars) == Array(one.rows[one.rows.count - 1].dropFirst(3)), "\(one.options)")
        }
    }
}
