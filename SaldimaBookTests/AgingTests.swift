// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.18 drew as Receivable Aging and Payable Aging of `party-desktop.gnucash`, from scripts/aging-answers.py.
@Suite("Who owes, and whom is owed, by age")
struct AgingTests {
    private struct Case: Decodable {
        let report: String, day: String
        let options: [String: AccountReportTests.Choice]
        let rows: [[String]]

        func text(_ key: String) -> String { if case .text(let text) = options[key] { text } else { "" } }
        func yes(_ key: String) -> Bool { if case .yes(let flag) = options[key] { flag } else { false } }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    @Test("each cell is what GnuCash draws")
    func pages() async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/aging.json")))
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/party-desktop.gnucash"))
        #expect(cases.count == 200)
        func dollars(_ money: Money) throws -> String { try money.formatted(fraction: 100) }
        var wrong = 0
        for one in cases {
            let order: AgingOrder = switch one.text("General/Sort By") {
            case "total": .total
            case "oldest-bracket": .oldest
            default: .name
            }
            let rows = try await store.aging(
                ofReceivables: one.report == "Receivable Aging", on: one.day, isAgedByPosting: one.text("General/Due or Post Date") == "postdate", order: order,
                isDescending: one.text("General/Sort Order") == "decreasing", showsSettled: one.yes("General/Show zero balance items"),
                hasEdgesOfGnuCash: true).filter { one.yes("General/Show all owners including inactive") || $0.partner.fields.isActive }
            let mine = try rows.map { row in try [row.partner.fields.name] + ([row.ages.ahead, row.ages.notDue] + row.ages.late + [row.total]).map(dollars) }
            // Without the titles and the sums.
            let right = one.rows.dropFirst().dropLast().map { $0.map { $0.replacing("$", with: "").replacing(",", with: "") } }
            if mine != right {
                wrong += 1
                if wrong <= 6 { Issue.record("\(one.report) \(one.day) \(one.options)\nmine  \(mine)\nright \(right)") }
            }
        }
        #expect(wrong == 0)
        await store.close()
    }
}
