// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

@Suite("Putting shares into lots")
struct LotMakingTests {
    private func copy(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lots-\(UUID().uuidString).gnucash")
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/\(name)-desktop.gnucash")).write(to: url)
        return url
    }

    private func names(_ store: BookStore) async throws -> [Guid: String] {
        var found: [Guid: String] = [:]
        func visit(_ accounts: [Account]) { for one in accounts { found[one.guid] = one.name; visit(one.children) } }
        visit(try await store.accounts())
        return found
    }

    /// Of each account and transaction, what all its sides are together.
    private func sums(_ store: BookStore) async throws -> [String: [Money]] {
        var found: [String: [Money]] = [:]
        for transaction in try await store.transactions() {
            for split in transaction.splits {
                let key = transaction.guid.rawValue + split.accountGuid.rawValue, old = found[key] ?? [.zero, .zero]
                found[key] = [try Money.add(old[0], split.value).normalized(), try Money.add(old[1], split.quantity ?? split.value).normalized()]
            }
        }
        return found
    }

    /// The same lots as in GnuCash, by scrubbing Fixtures/books/portfolio-desktop.gnucash there, where nothing was split or merged.
    @Test("the oldest first, and a sale from several is divided")
    func lots() async throws {
        let url = try copy("portfolio"), store = try BookStore(url: url)
        let before = try await sums(store), names = try await names(store), portfolio = try await store.portfolio(on: "2025-12-31")
        #expect(try await store.shareLots(from: "2025-01-01", to: "2025-12-31").loose == 55)
        let made = try await store.makeLots(named: "Lot", ids: SeededIDGenerator(start: 5_000))
        #expect(made == 55)
        #expect(try await sums(store) == before)
        #expect(try await store.portfolio(on: "2025-12-31") == portfolio)
        await store.close()

        // Everything is still there when it is read again.
        let again = try BookStore(url: url), found = try await again.shareLots(from: "2025-01-01", to: "2025-12-31")
        #expect(found.loose == 0)
        func lots(_ name: String) -> [ShareLots.Lot] { found.rows.first { $0.name == name }?.lots ?? [] }
        func cents(_ money: Money) -> Int { Int((Double(money.num) / Double(money.denom) * 100).rounded()) }
        let alder = lots("Alder Mills")
        #expect(alder.map(\.title) == ["Lot 1", "Lot 2", "Lot 3"] && alder.map { cents($0.sums.short) } == [60_000, 5_000, 0] && alder.map(\.closed) == ["2025-10-06", nil, nil])
        #expect(lots("Birch Rail").map { cents($0.sums.short) } == [150_000, 0] && lots("Elm Export").map { cents($0.sums.sold) }.last == 0)
        #expect(lots("Sage Group").map { cents($0.sums.short) } == [26, 1_333, 151])
        // Sold before it was bought.
        #expect(lots("Nutmeg").map { [cents($0.sums.sold), cents($0.sums.soldCost), cents($0.sums.short), cents($0.sums.cost)] } == [[30_000, 24_000, 6_000, -20_000]] && lots("Oak Street").map(\.closed) == ["2025-04-17", nil])
        // One became three, and three became one: no lot of its own, and the cost stays.
        #expect(lots("Dogwood Bank").count == 2 && lots("Fir Resorts").map { cents($0.sums.cost) } == [180_000] && lots("Larkspur").map { [cents($0.sums.short), cents($0.sums.cost)] } == [[10_000, 0], [-2_000, 24_000]])
        let dogwood = lots("Dogwood Bank")
        #expect(try dogwood.reduce(Money.zero) { try Money.add($0, $1.shares) }.normalized() == Money(num: 2117, denom: 40))
        #expect(!names.isEmpty)
        #expect(try await again.makeLots(named: "Lot", ids: SeededIDGenerator(start: 9_000)) == 0)
        await again.close()
    }

    @Test("lots that are there already keep what is in them")
    func others() async throws {
        let store = try BookStore(url: copy("lots"))
        let before = try await sums(store), old = try await store.shareLots(from: "2023-01-01", to: "2025-12-31")
        #expect(old.loose == 1)
        #expect(try await store.makeLots(named: "Lot", ids: SeededIDGenerator(start: 5_000)) == 1)
        let new = try await store.shareLots(from: "2023-01-01", to: "2025-12-31")
        #expect(new.loose == 0 && new.rows[0] == old.rows[0] && new.rows[1].lots.map(\.title) == ["Birch 1", "Lot 2"])
        #expect(try await sums(store) == before)
        await store.close()
    }
}
