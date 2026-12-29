// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew, from scripts/average-answers.py.
@Suite("Shares at average cost")
struct AverageCostTests {
    private struct Case: Decodable {
        let account: String, from: String, to: String, capital: Bool, rows: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let kinds: [String: AverageCost.Kind] = [
        "Open Long": .opened, "Buy": .bought, "Sell": .sold, "Open Short": .soldShort, "Short Sell": .soldMoreShort, "Cover Buy": .coveredShort, "Dividend": .dividend,
        "Compensatory dividend": .dividendOwed, "Return of capital": .returned, "Notional distribution (capital gain)": .distribution, "Stock split": .split,
        "Reverse split": .merged, "Dividend reinvestment (w/o remainder)": .reinvested,
    ]

    private static func cents(_ text: String) -> Int { Int(text.filter { $0.isNumber || $0 == "-" }) ?? 0 }
    private static func cents(_ money: Money) -> Int { Int((Double(money.num) / Double(money.denom) * 100).rounded()) }

    private func open(_ name: String) throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(name)-desktop.gnucash")) }

    private func account(_ name: String, in store: BookStore) async throws -> Guid {
        var found: Guid?
        func visit(_ accounts: [Account]) { for one in accounts { if one.name == name { found = one.guid }; visit(one.children) } }
        visit(try await store.accounts())
        return try #require(found)
    }

    @Test("everything that can happen to shares, one after the other")
    func steps() async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/average.json")))
        #expect(cases.count == 18)
        let store = try open("average")
        for one in cases {
            let id = try await account(one.account, in: store), place = "\(one.account) \(one.from) \(one.to) \(one.capital)"
            let mine = try await store.averageCost(of: id, from: one.from, to: one.to, capitalizes: one.capital)
            #expect(mine.steps.map(\.words) == one.rows.map { $0[1] } && mine.isComplete, "\(place)")
            for (step, row) in zip(mine.steps, one.rows) {
                #expect(step.kind == Self.kinds[row[4]], "\(place) \(row[1])")
                func shares(_ text: String) -> Double { Double(text.split(separator: " ")[0]) ?? 0 }
                #expect(Double(step.moved.num) / Double(step.moved.denom) == shares(row[2]) && Double(step.left.num) / Double(step.left.denom) == shares(row[3]), "\(place) \(row[1])")
                let numbers = [step.paid, step.dividend, step.sold, step.fees, step.cost, step.soldCost, step.gross].map(Self.cents)
                #expect(numbers == [Self.cents(row[7]), Self.cents(row[9]), Self.cents(row[10]), Self.cents(row[8]) + Self.cents(row[11]), Self.cents(row[17]), Self.cents(row[19]), Self.cents(row[22])], "\(place) \(row[1])")
                #expect(Self.cents(step.grossSoFar) == Self.cents(row[25]), "\(place) \(row[1])")
                // There the gain that was written down is negative, as it stands in the income account.
                if step.isSale { #expect(Self.cents(step.written) == -Self.cents(row[23]), "\(place) \(row[1])") }
                // Without its costs of buying in the cost, GnuCash adds them to the gain. We take them away.
                let wrong = one.capital ? 0 : mine.steps.isEmpty ? 0 : 2 * (one.account == "Alder Mills" ? (row[0].hasSuffix("24") && row[0] < "04/01/24" ? 1000 : 1500) : 0)
                #expect(Self.cents(step.netSoFar) == Self.cents(row[26]) - wrong && Self.cents(step.withDividends) == Self.cents(row[27]) - wrong, "\(place) \(row[1])")
            }
        }
        await store.close()
    }

    @Test("costs as an expense, euros, and shares sold before they were bought with fees, which GnuCash does not know")
    func others() async throws {
        let store = try open("average")
        func steps(_ name: String) async throws -> [AverageCost.Step] { try await store.averageCost(of: account(name, in: store), from: "2024-01-01", to: "2026-12-31").steps }
        let birch = try await steps("Birch Rail")
        #expect(birch.map(\.kind) == [.opened, .sold, .sold] && birch.map { Self.cents($0.cost) } == [200_800, 120_480, 0] && birch.map { Self.cents($0.gross) } == [0, -10_320, 29_520])
        // 1,008.00 at 1.10, and a sale at 1.04.
        let elm = try await steps("Elm Export")
        #expect(elm.map(\.kind) == [.opened, .dividend, .sold] && elm.map { Self.cents($0.cost) } == [110_880, 110_880, 66_528] && elm.map { Self.cents($0.sold) } == [0, 0, 67_600])
        #expect(elm.map { Self.cents($0.dividend) } == [0, 4_494, 0] && elm.map { Self.cents($0.gross) } == [0, 0, 23_248])
        let nutmeg = try await steps("Nutmeg")
        #expect(nutmeg.map(\.kind) == [.soldShort, .dividendOwed, .soldMoreShort, .coveredShort, .coveredShort])
        #expect(nutmeg.map { Self.cents($0.cost) } == [-99_500, -99_500, -158_900, -105_933, 0] && nutmeg.last.map { Self.cents($0.grossSoFar) } == 3_900)
        await store.close()

        // A gain in a transaction of its own belongs to the sale before it.
        let other = try open("portfolio"), cedar = try await other.averageCost(of: account("Cedar Tools", in: other), from: "2025-01-01", to: "2025-12-31").steps
        #expect(cedar.map(\.kind) == [.opened, .sold, .gain, .sold] && cedar.map { Self.cents($0.cost) } == [80_000, 40_000, 40_000, 0] && Self.cents(cedar[2].written) == 10_000)
        let oak = try await other.averageCost(of: account("Oak Street", in: other), from: "2025-08-01", to: "2025-12-31").steps
        #expect(oak.map(\.kind) == [.opened] && oak.map { Self.cents($0.each) } == [3_330] && oak.map { Self.cents($0.netSoFar) } == [10_000])
        #expect(try await other.averageCost(of: account("Bank", in: other), from: "2025-01-01", to: "2025-12-31").steps.isEmpty)
        await other.close()
    }
}
