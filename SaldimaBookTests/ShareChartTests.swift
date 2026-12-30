// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew, from scripts/share-chart-answers.py.
@Suite("Charts of shares, currencies and prices")
struct ShareChartTests {
    private struct Case: Decodable {
        struct Pair: Decodable {
            let name: String, day: Int, value: Double

            init(from decoder: any Decoder) throws {
                var list = try decoder.unkeyedContainer()
                if let text = try? list.decode(String.self) { (name, day) = (text, 0) } else { (name, day) = ("", try list.decode(Int.self)) }
                value = try list.decode(Double.self)
            }
        }

        let book: String, report: String, source: String
        let day: String?, most: Int?, unit: String?
        let other: String?
        let rows: [Pair]

        enum CodingKeys: String, CodingKey { case book, report, source, day, most, unit, other = "in", rows }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private func cases(_ report: String) throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/share-charts.json"))).filter { $0.report == report }
    }

    private func open(_ name: String) throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(name).gnucash")) }

    @Test("the assets by currency and share")
    func units() async throws {
        let cases = try cases("Securities")
        #expect(cases.count == 40)
        for one in cases {
            let store = try open(one.book), book = try await store.reportBook()
            await store.close()
            var options = ChartOptions()
            options.maximum = try #require(one.most)
            options.prices = switch one.source {
            case "pricedb-before": .before
            case "pricedb-latest": .latest
            case "average-cost": .averageCost
            case "weighted-average": .weighted
            default: .nearest
            }
            let mine = try book.byUnit(on: try #require(one.day), base: CommodityRef(space: "CURRENCY", id: "USD"), options)
            func text(_ name: String, _ value: Double) -> String { "\(name) \(Int((value * 100).rounded()))" }
            let lines = mine.series.map { line in
                let name = if case .unit(let unit) = line.name { unit.id } else { "Other" }
                return text(name, Double(line.amounts[0].num) / Double(line.amounts[0].denom))
            }
            // Two with the same amount stand in any order there, so either can be the one that has no room.
            func bare(_ lines: [String]) -> [String] { options.maximum < 24 ? lines.map { String($0.drop { $0 != " " }) } : lines }
            #expect(bare(lines).sorted() == bare(one.rows.map { text($0.name, $0.value) }).sorted(), "\(one.book) \(one.day ?? "") \(one.source) \(options.maximum)")
        }
    }

    @Test("prices from day to day")
    func prices() async throws {
        let cases = try cases("Price").filter { !$0.rows.isEmpty }
        #expect(cases.count == 19)
        for one in cases {
            let store = try open(one.book), year = one.book == "currency-desktop" ? "2026" : "2025"
            let unit = try #require(one.unit).split(separator: ":").map(String.init), other = CommodityRef(space: "CURRENCY", id: try #require(one.other))
            let source: PriceHistorySource = one.source == "pricedb" ? .list : one.source == "weighted-average" ? .mean : .paid
            let mine = try await store.priceHistory(of: CommodityRef(space: unit[0], id: unit[1]), in: other, from: year + "-01-01", to: year + "-12-31", source)
            await store.close()
            #expect(mine.count == one.rows.count && mine.map(\.day) == mine.map(\.day).sorted())
            for (point, right) in zip(mine, one.rows.sorted { $0.day < $1.day }) {
                #expect(abs(Double(point.price.num) / Double(point.price.denom) - right.value) < 0.000_001, "\(one.unit ?? "") \(one.source) \(point.day)")
            }
        }
    }

    @Test("a price that is only listed the other way around")
    func turned() async throws {
        let store = try open("currency-desktop")
        let yen = try await store.priceHistory(of: CommodityRef(space: "CURRENCY", id: "JPY"), in: CommodityRef(space: "CURRENCY", id: "USD"), from: "2026-01-01", to: "2026-12-31", .list)
        #expect(yen.map(\.day) == ["2026-02-01", "2026-11-30"] && yen.first?.price == (try? Money(num: 6_780, denom: 1_000_000).normalized()))
    }
}
