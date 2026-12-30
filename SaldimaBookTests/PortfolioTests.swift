// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew, from scripts/portfolio-answers.py.
@Suite("Shares and what they brought")
struct PortfolioTests {
    private struct Case: Decodable {
        let report: String, day: String, basis: String, fees: String, source: String
        let listed: Bool
        let rows: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func cases(_ report: String) throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/portfolios.json"))).filter { $0.report == report }
    }

    private func open() throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/portfolio-desktop.gnucash")) }

    private static func source(_ name: String) -> PriceSource { name == "pricedb-latest" ? .latest : name == "pricedb-before" ? .before : .nearest }
    private static func cents(_ text: String) -> Int? { text.isEmpty ? nil : Int(text.filter { $0.isNumber || $0 == "-" }) }
    private static func cents(_ money: Money) -> Int { Int(money.num * (100 / money.normalized().denom) * money.normalized().denom / money.denom) }

    @Test("costs, gains, dividends and rates are GnuCash's")
    func gains() async throws {
        let cases = try cases("Advanced Portfolio"), store = try open()
        #expect(cases.count == 44)
        var compared = 0
        for one in cases {
            var options = PortfolioOptions()
            options.showsEmpty = true
            options.basis = one.basis == "fifo-basis" ? .firstIn : one.basis == "filo-basis" ? .lastIn : .average
            options.fees = one.fees == "include-in-gain" ? .inGain : one.fees == "ignore-brokerage" ? .leftOut : .inBasis
            (options.prices, options.prefersList) = (Self.source(one.source), one.listed)
            let mine = try await store.portfolio(on: one.day, options), head = one.rows[0]
            for row in mine.rows {
                // GnuCash takes the whole fee from each of two shares that were bought together, and has no cost for shares that were
                // sold before they were bought (docs/UPSTREAM.md). Without a list it rounds a price in euros to the cent.
                guard !["Pine Paper", "Quince", "Nutmeg"].contains(row.name), one.listed || row.name != "Elm Export" else { continue }
                let right = Dictionary(zip(head, try #require(one.rows.first { $0[0] == row.name }))) { first, _ in first }
                let sums = row.sums
                let all: [(String, Int?)] = [
                    ("Basis", Self.cents(sums.basis)), ("Value", Self.cents(sums.value)), ("Money In", Self.cents(sums.moneyIn)), ("Money Out", Self.cents(sums.moneyOut)),
                    ("Realized Gain", Self.cents(sums.realized)), ("Unrealized Gain", Self.cents(sums.unrealized)), ("Total Gain", Self.cents(sums.gain)),
                    ("Income", Self.cents(sums.income)), ("Total Return", Self.cents(sums.back)), ("Rate of Gain", sums.rateOfGain), ("Rate of Return", sums.rateOfReturn),
                ] + (options.fees == .leftOut ? [] : [("Brokerage Fees", Self.cents(sums.fees))])
                for (name, value) in all {
                    let told = Self.cents(right[name] ?? "")
                    // Half a cent of a price in euros went the other way there, once.
                    let isClose = row.name == "Elm Export" && abs((value ?? 0) - (told ?? 0)) <= 1
                    #expect(value == told || isClose, "\(one.day) \(one.basis) \(one.fees) \(one.source) \(row.name): \(name)")
                    compared += 1
                }
            }
        }
        #expect(compared > 7_000)
    }

    @Test("a fee for two at once is counted once, and shares can be sold before they are bought")
    func ours() async throws {
        let store = try open()
        var options = PortfolioOptions()
        options.fees = .inBasis
        let mine = try await store.portfolio(on: "2025-12-31", options)
        func sums(_ name: String) throws -> Portfolio.Sums { try #require(mine.rows.first { $0.name == name }).sums }
        let (pine, quince, nutmeg) = (try sums("Pine Paper"), try sums("Quince"), try sums("Nutmeg"))
        #expect(pine.fees == Money.parsed("1") && quince.fees == Money.parsed("3"))
        #expect(pine.moneyIn == Money.parsed("101") && quince.moneyIn == Money.parsed("363"))
        // Ten were sold for 498, and six of them bought back for 240.
        #expect(nutmeg.realized == Money.parsed("58.80") && nutmeg.basis == Money.parsed("-199.20") && nutmeg.unrealized == Money.parsed("31.20"))
        #expect(nutmeg.gain == Money.parsed("90") && mine.isComplete)
        #expect(!mine.rows.contains { $0.name == "Cedar Tools" })
    }

    @Test("what the shares are worth is what GnuCash says, at its price")
    func worth() async throws {
        let cases = try cases("Investment Portfolio"), store = try open()
        #expect(cases.count == 12)
        for one in cases {
            var options = PortfolioOptions()
            options.showsEmpty = true
            options.prices = Self.source(one.source)
            for row in try await store.portfolio(on: one.day, options).rows {
                let right = try #require(one.rows.first { $0[0] == row.name })
                #expect(try row.shares.formatted(fraction: 10_000).replacing("-", with: "") == right[3].filter { $0 != "," && $0 != "-" }, "\(one.day) \(row.name)")
                // Without a price in the list it says nothing, where the other report takes what was paid.
                if right[4] != "$0.00" { #expect(Self.cents(row.sums.value) == Self.cents(right[5]), "\(one.day) \(one.source) \(row.name)") }
            }
        }
    }
}

private extension Money {
    static func parsed(_ text: String) -> Money? { try? Money.parseExact(text).normalized() }
}
