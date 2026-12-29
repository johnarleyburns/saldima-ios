// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Which rate GnuCash 5.16 finds in random lists of prices, from scripts/rate-answers.py.
@Suite("Exchange rates")
struct ExchangeTests {
    private struct Book: Decodable { let prices, answers: [[String]] }

    @Test("each rate is the one that GnuCash finds")
    func rates() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/answers/rates.json")
        let books = try JSONDecoder().decode([Book].self, from: Data(contentsOf: url))
        func unit(_ code: String) -> CommodityRef { .init(space: code == "ACME" ? "INVENTED" : "CURRENCY", id: code) }
        func number(_ text: String) throws -> Money {
            let parts = text.split(separator: "/").compactMap { Int64($0) }
            return try Money(num: parts[0], denom: parts[1])
        }
        var count = 0
        for book in books {
            let exchange = Exchange(try book.prices.map { one in
                Price(guid: try #require(Guid(String(repeating: "a", count: 32))), commodity: unit(one[0]), currency: unit(one[1]), date: one[2], source: "", type: "", value: try number(one[3]))
            })
            for one in book.answers {
                for (index, source) in [PriceSource.nearest, .before, .latest].enumerated() {
                    let found = exchange.rate(unit(one[0]), in: unit(one[1]), on: one[2], source)
                    #expect(found == Rate(try number(one[3 + index])), "\(one) \(source) \(book.prices)")
                    count += 1
                }
            }
        }
        #expect(count > 2_000)
    }

    @Test("large amounts are counted without going wrong")
    func large() throws {
        let rate = try #require(Rate(Money(num: 1, denom: 3)))
        #expect(try rate.of(Money(num: 100, denom: 1)) == Money(num: 33_33, denom: 100))
        #expect(try rate.of(Money(num: -200, denom: 1)) == Money(num: -66_67, denom: 100))
        #expect(try rate.of(Money(num: 9_000_000_000_000, denom: 1)) == Money(num: 3_000_000_000_000, denom: 1))
        #expect(throws: MoneyError.self) { try #require(Rate(Int128(Int64.max), 1)).of(Money(num: Int64.max, denom: 1)) }
    }
}
