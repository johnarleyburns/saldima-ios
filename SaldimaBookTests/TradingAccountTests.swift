// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// `trading-*-desktop.gnucash` are two books after "Check & Repair" of GnuCash 5.16 put trading accounts into them (scripts/make-trading-fixtures.py).
@Suite("Trading accounts")
struct TradingAccountTests {
    private static let books = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books")

    private func copy(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trading-\(UUID().uuidString).gnucash")
        try Data(contentsOf: Self.books.appendingPathComponent("\(name)-desktop.gnucash")).write(to: url)
        return url
    }

    /// Every side of every entry as the file has it, with the names of the accounts.
    private func sides(_ url: URL) throws -> [String: [String]] {
        let raw = try Data(contentsOf: url), text = String(decoding: raw.starts(with: [0x1F, 0x8B]) ? try Gzip.inflate(raw) : raw, as: UTF8.self)
        var names: [Substring: (name: String, parent: Substring, unit: String)] = [:]
        for match in text.matches(of: #/<gnc:account version.*?</gnc:account>/#.dotMatchesNewlines()) {
            let one = match.output
            guard let id = one.firstMatch(of: #/act:id type="guid">(\w+)/#)?.output.1, let name = one.firstMatch(of: #/<act:name>(.*?)</#)?.output.1 else { continue }
            let unit = one.firstMatch(of: #/<cmdty:id>(.*?)</#)?.output.1 ?? "", scu = one.firstMatch(of: #/commodity-scu>(\d+)/#)?.output.1 ?? ""
            names[id] = (String(name), one.firstMatch(of: #/act:parent type="guid">(\w+)/#)?.output.1 ?? "", "\(unit)/\(scu)")
        }
        func path(_ id: Substring) -> String { names[id].map { one in names[one.parent].map { _ in path(one.parent) + ":" + one.name } ?? "" } ?? "" }
        var found: [String: [String]] = [:]
        for match in text.matches(of: #/<gnc:transaction version.*?</gnc:transaction>/#.dotMatchesNewlines()) {
            let one = match.output
            let title = [one.firstMatch(of: #/<ts:date>(.{10})/#)?.output.1 ?? "", one.firstMatch(of: #/<trn:description>(.*?)</#)?.output.1 ?? ""].joined(separator: " ")
            for side in one.matches(of: #/<trn:split>.*?</trn:split>/#.dotMatchesNewlines()) {
                let part = side.output
                guard let account = part.firstMatch(of: #/split:account type="guid">(\w+)/#)?.output.1 else { continue }
                found[title, default: []].append("\(path(account)) \(names[account]?.unit ?? "") \(part.firstMatch(of: #/<split:value>(.*?)</#)?.output.1 ?? "") \(part.firstMatch(of: #/<split:quantity>(.*?)</#)?.output.1 ?? "")")
            }
        }
        return found.mapValues { $0.sorted() }
    }

    @Test("the option puts the same sides into every entry as GnuCash does", arguments: ["currency", "assistant"])
    func same(name: String) async throws {
        let url = try copy(name), store = try BookStore(url: url), before = try sides(url)
        #expect(try await !store.usesTradingAccounts())
        try await store.setTradingAccounts(true)
        let right = try sides(Self.books.appendingPathComponent("trading-\(name)-desktop.gnucash")), mine = try sides(url)
        #expect(mine.count == right.count && mine != before)
        for (title, sides) in right { #expect(mine[title] == sides, "\(title)") }
        // Without the option they stay.
        try await store.setTradingAccounts(false)
        #expect(try await !store.usesTradingAccounts() && sides(url) == mine)
    }

    @Test("nobody sees them, and every report is as without them")
    func hidden() async throws {
        let with = try BookStore(url: copy("trading-currency")), without = try BookStore(url: copy("currency"))
        #expect(try await with.usesTradingAccounts())
        func names(_ accounts: [Account]) -> [String] { accounts.flatMap { [$0.name] + names($0.children) } }
        #expect(try await names(with.accounts()) == names(without.accounts()))
        #expect(try await with.transactions().map(\.splits.count).sorted() == without.transactions().map(\.splits.count).sorted())
        let one = try await with.reportBook(), other = try await without.reportBook()
        for source in PriceSource.allCases {
            var options = BalanceSheetOptions()
            options.table.prices = source
            #expect(try one.balanceSheet(on: "2026-12-31", options).map(\.amounts) == other.balanceSheet(on: "2026-12-31", options).map(\.amounts))
        }
        #expect(try one.cashFlow(from: "2026-01-01", to: "2026-12-31").map(\.amounts) == other.cashFlow(from: "2026-01-01", to: "2026-12-31").map(\.amounts))
        #expect(try await with.faults().isSound)
    }

    @Test("an entry that is new, changed or deleted keeps them right")
    func changes() async throws {
        let url = try copy("trading-currency"), store = try BookStore(url: url), ids = SeededIDGenerator(start: 9_000)
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let accounts = Dictionary(uniqueKeysWithValues: flat(try await store.accounts()).map { ($0.name, $0.guid) })
        let acme = try #require(accounts["Acme"]), bank = try #require(accounts["Bank"])
        try await store.record(
            Trade(id: ids.guid(), kind: .buy, date: "2026-12-20", description: "Three more", shares: acme, quantity: Money(num: 3, denom: 1), amount: Money(num: 400, denom: 1), money: bank), ids: ids)
        func trading(_ title: String) throws -> [String] { try sides(url)[title, default: []].filter { $0.hasPrefix(":Trading") } }
        #expect(try trading("2026-12-20 Three more") == [":Trading:CURRENCY:USD USD/100 40000/100 40000/100", ":Trading:INVENTED:ACME ACME/10000 -40000/100 -30000/10000"])
        // The others are as they were, to the letter.
        let right = try sides(Self.books.appendingPathComponent("trading-currency-desktop.gnucash"))
        for (title, sides) in right { #expect(try self.sides(url)[title] == sides) }
        // What stays in one currency has none.
        try await store.repair(ids: ids)
        #expect(try trading("2026-06-01 Food").isEmpty && trading("2026-12-20 Three more").count == 2)
    }
}
