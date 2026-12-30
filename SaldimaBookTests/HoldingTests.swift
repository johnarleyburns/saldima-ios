// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `assistant-desktop.gnucash` is `average-desktop.gnucash` after five rounds with the stock assistant of GnuCash 5.16, all on December 30, 2026.
/// Alder Mills: $35 of capital came back, and $70 was counted as paid out. Birch Rail, of which there were none: 20 sold for $1,000, $5 of capital
/// paid to their owner, and 10 bought back for $450 with $50 entered as the profit.
@Suite("What is left of the shares")
struct HoldingTests {
    private static let books = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books")

    private func money(_ whole: Int64) -> Money { (try? Money(num: whole, denom: 1)) ?? .zero }

    private func holding(_ name: String, in book: String) async throws -> Holding {
        let store = try BookStore(url: Self.books.appendingPathComponent("\(book)-desktop.gnucash"))
        func all(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + all($0.children) } }
        let found = all(try await store.accounts()).first { $0.name == name }
        let account = try #require(found)
        return try await store.holding(in: account.guid, through: "2026-12-31")
    }

    @Test("the entries of GnuCash's stock assistant are understood")
    func assistant() async throws {
        let before = try await holding("Alder Mills", in: "average"), after = try await holding("Alder Mills", in: "assistant")
        #expect(before.count == money(35) && after.count == money(35))
        let old = try #require(before.cost(of: before.count, in: "USD")), new = try #require(after.cost(of: after.count, in: "USD"))
        #expect(try Money.add(old, money(35)) == new)

        let short = try await holding("Birch Rail", in: "assistant")
        #expect(short.count == money(-10))
        #expect(short.cost(of: money(10), in: "USD") == (try Money(num: 49750, denom: 100).normalized()))
        #expect(short.cost(of: money(11), in: "USD") == nil)
    }

    @Test("a fee belongs to the shares it was paid for, and a split to all of them")
    func lots() throws {
        var holding = Holding()
        holding.add(money(10), for: money(100), in: "USD")
        holding.add(money(10), for: money(300), in: "USD")
        holding.add(money(20), for: .zero, in: "USD")
        #expect(holding.count == money(40) && holding.cost(of: money(20), in: "USD") == money(100))
        holding.change(money(-40), in: "USD")
        #expect(holding.cost(of: money(20), in: "USD") == money(80) && holding.cost(of: money(40), in: "USD") == money(360))
        // More sold than there were: ten of the fifty begin a new side.
        holding.add(money(-50), for: money(-500), in: "USD")
        #expect(holding.count == money(-10) && holding.cost(of: money(10), in: "USD") == money(100))
        #expect(holding.cost(of: money(10), in: "EUR") == nil)
    }
}
