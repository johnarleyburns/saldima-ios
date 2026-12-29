// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Sales tax and discounts. `scripts/tax-answers.py` had GnuCash 5.5 post these invoices.
@Suite("What an invoice with sales tax and discounts comes to")
struct InvoiceMathTests {
    private struct Answers: Decodable {
        struct Line: Decodable {
            let quantity: String, price: String, account: String, tax: String, included: Bool
            let discount: Int64?, isPercent: Bool?, how: String?
            let net: Int64
        }
        struct Case: Decodable {
            let bill: Bool, credit: Bool, total: Int64, lines: [Line], posted: [Posted]
        }
        struct Posted: Decodable {
            let account: String, cents: Int64

            init(from decoder: any Decoder) throws {
                var list = try decoder.unkeyedContainer()
                account = try list.decode(String.self)
                cents = try list.decode(Int64.self)
            }
        }
        struct Rate: Decodable {
            let isPercent: Bool, thousandths: Int64, account: String

            init(from decoder: any Decoder) throws {
                var list = try decoder.unkeyedContainer()
                isPercent = try list.decode(Bool.self)
                thousandths = try list.decode(Int64.self)
                account = try list.decode(String.self)
            }
        }
        let tables: [String: [Rate]], cases: [Case]
    }

    private static let ids = SystemIDGenerator()

    private static func size(_ money: Money, _ coins: Int64) -> Int64 { money.num * (coins / money.denom) }

    private static func money(_ text: String) throws -> Money {
        let parts = text.split(separator: "/").compactMap { Int64($0) }
        return try Money(num: parts[0], denom: parts[1])
    }

    @Test("GnuCash puts the same into the same accounts, 420 times", arguments: [("taxes", 100), ("taxes-yen", 1), ("taxes-dinar", 1_000)] as [(String, Int64)])
    func sameAsDesktop(file: String, coins: Int64) throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/answers/\(file).json")
        let answers = try JSONDecoder().decode(Answers.self, from: Data(contentsOf: url))
        #expect(answers.cases.count == 420)
        let accounts = Dictionary(uniqueKeysWithValues: ["I1", "I2", "E1", "E2", "T1", "T2"].map { ($0, Self.ids.guid()) })
        let names = Dictionary(uniqueKeysWithValues: accounts.map { ($1, $0) })
        var tables: [String: TaxTable] = [:]
        for (name, rates) in answers.tables where !rates.isEmpty {
            tables[name] = TaxTable(guid: Self.ids.guid(), name: name, entries: try rates.map { rate in
                TaxTableEntry(
                    accountGuid: try #require(accounts[rate.account]), type: rate.isPercent ? .percent : .value,
                    amount: try Money(num: rate.thousandths, denom: 1000))
            })
        }
        let known = Dictionary(uniqueKeysWithValues: tables.values.map { ($0.guid, $0) })
        var wrong = 0
        for one in answers.cases {
            let lines = try one.lines.map { line in
                let quantity = try Self.money(line.quantity)
                var discount: LineDiscount?
                if let amount = line.discount {
                    let order = try #require(LineDiscount.Order(rawValue: line.how ?? ""))
                    discount = LineDiscount(amount: try Money(num: amount, denom: 1000), isPercent: line.isPercent == true, order: order)
                }
                return DocumentLine(
                    day: "", text: "", quantity: one.credit ? quantity.negated() : quantity, price: try Self.money(line.price),
                    account: accounts[line.account], discount: discount,
                    tax: tables[line.tax].map { LineTax(table: $0.guid, isIncluded: line.included) })
            }
            let worked = try WorkedLines(lines, coins: coins) { known[$0] }
            let turn: Int64 = one.credit ? -1 : 1, side: Int64 = one.bill ? 1 : -1
            let nets = worked.nets.map { Self.size($0, coins) * turn }, total = Self.size(worked.total, coins) * turn
            var posted: [String: Int64] = [:]
            for share in try BookStore.shares(lines, worked) { posted[names[share.account] ?? ""] = Self.size(share.amount, coins) * side }
            var expected: [String: Int64] = [:]
            for side in one.posted where side.account.count == 2 { expected[side.account] = side.cents }
            let isSame = nets == one.lines.map(\.net) && total == one.total && posted.filter { $0.value != 0 } == expected.filter { $0.value != 0 }
            if !isSame { wrong += 1 }
        }
        #expect(wrong == 0)
    }

    @Test("a tax that is missing, or numbers too large, are refused and never guessed")
    func refused() throws {
        let one = try Money(num: 1, denom: 1), huge = try Money(num: .max, denom: 1)
        let line = DocumentLine(day: "", text: "", quantity: one, price: one, account: nil, tax: LineTax(table: Self.ids.guid()))
        #expect(throws: BusinessError.unknownTax) { try WorkedLines([line]) { _ in nil } }
        let large = DocumentLine(day: "", text: "", quantity: huge, price: huge, account: nil)
        #expect(throws: MoneyError.overflow) { try WorkedLines([large]) { _ in nil } }
    }
}
