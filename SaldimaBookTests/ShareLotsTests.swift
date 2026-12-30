// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew, from scripts/lots-answers.py.
@Suite("Shares in lots")
struct ShareLotsTests {
    private struct Case: Decodable {
        let from: String, to: String, closed: Bool, rows: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    @Test("what was bought and sold, what is left, and the gains by how long they were kept")
    func lots() async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/lots.json")))
        #expect(cases.count == 12)
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/lots-desktop.gnucash"))
        func cents(_ text: String) -> Int { Int(text.filter { $0.isNumber || $0 == "-" }) ?? 0 }
        func cents(_ money: Money) -> Int { Int((Double(money.num) / Double(money.denom) * 100).rounded()) }
        for one in cases {
            let mine = try await store.shareLots(from: one.from, to: one.to, showsClosed: one.closed)
            let right = one.rows.filter { !["Lot Title", "Account Lots Total", "Grand Total", ""].contains($0[0]) }
            let lots = mine.rows.flatMap(\.lots)
            #expect(lots.map(\.title) == right.map { $0[0] }, "\(one.from) \(one.to)")
            func list(_ sums: ShareLots.Sums) -> [Int] { [sums.bought, sums.soldCost, sums.sold, sums.cost, sums.value, sums.short, sums.long, sums.openShort, sums.openLong].map { cents($0) } }
            func list(_ row: [String]) -> [Int] { [4, 8, 9, 12, 13, 14, 15, 17, 18].map { cents(row[$0]) } }
            for (lot, row) in zip(lots, right) {
                #expect(list(lot.sums) == list(row), "\(one.from) \(one.to) \(lot.title)")
                // How long a year is there we could not find out: some differ by a tenth of a percent.
                #expect(abs((lot.rate ?? 0) - cents(row[16]) * 10) <= 20 && abs((lot.openRate ?? 0) - cents(row[19]) * 10) <= 20, "\(one.from) \(one.to) \(lot.title) \(lot.rate ?? 0) \(lot.openRate ?? 0)")
            }
            #expect(list(mine.total) == list(try #require(one.rows.last)))
        }
        let whole = try await store.shareLots(from: "2023-01-01", to: "2025-12-31")
        #expect(whole.isComplete && whole.rows.map(\.loose) == [0, 1, 0, 0, 0])
        #expect(whole.rows.flatMap(\.lots).filter(\.isMixed).map(\.title) == ["Cedar 1"] && whole.rows.first?.lots.first?.closed == "2025-03-03")
        // The price of the day itself counts, and without one nothing is said to be lost.
        #expect(try await store.shareLots(from: "2023-01-01", to: "2024-12-31").total.value.num > 0)
        let early = try await store.shareLots(from: "2023-01-01", to: "2024-11-30")
        #expect(!early.isComplete && early.total.openLong.num == 0 && early.total.openShort.num == 0)
        await store.close()
    }
}
