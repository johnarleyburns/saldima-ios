// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Checked against the instructions for Form 8582 of 2026.
@Suite("How much of the losses of rented houses counts")
struct RentalLossesTests {
    private func money(_ dollars: Int64) throws -> Money { try Money(num: dollars, denom: 1) }

    private func losses(_ results: [Int: Int64], income: Int64?, _ filing: LossFiling = .whole, carried: [Int: Int64] = [:], free: Set<Int> = []) throws -> RentalLosses? {
        try RentalLosses(
            of: results.mapValues { try money($0) }, .init(year: .init(income: income.map { try money($0) }, filing: filing), carried: carried.mapValues { try money($0) }, free: free))
    }

    private func words(_ amounts: [Int: Money]?) throws -> String {
        try #require(amounts).sorted { $0.key < $1.key }.map { "\($0.key): \(try $0.value.formatted(fraction: 100))" }.joined(separator: ", ")
    }

    @Test("up to 100,000 of income 25,000 count, and from 150,000 nothing", arguments: [
        (Int64(90_000), LossFiling.whole, Int64(25_000)), (100_000, .whole, 25_000), (130_000, .whole, 10_000), (150_000, .whole, 0), (400_000, .whole, 0),
        (40_000, .apart, 12_500), (60_000, .apart, 7_500), (75_000, .apart, 0), (10_000, .separate, 0),
    ])
    func allowance(income: Int64, filing: LossFiling, most: Int64) throws {
        #expect(try RentalLosses.allowance(.init(income: money(income), filing: filing)) == money(most))
        let found = try losses([1: -30_000], income: income, filing)
        #expect(try found?.allowed[1] == money(-most) && found?.later[1] == money(30_000 - most))
    }

    @Test("gains of other houses take losses first, and the rest is divided by what each one lost")
    func several() throws {
        let found = try losses([1: 10_000, 2: -30_000, 3: -10_000], income: 130_000)
        // 40,000 less 10,000 and the allowance of 10,000 leaves 20,000.
        #expect(try words(found?.allowed) == "2: -15000.00, 3: -5000.00" && words(found?.later) == "2: 15000.00, 3: 5000.00")
        // Nothing is lost, so nobody needs to know the income.
        #expect(try words(losses([1: 10_000, 2: -9_000], income: nil)?.allowed) == "2: -9000.00")
        #expect(try losses([1: 1_000, 2: -9_000], income: nil) == nil)
    }

    @Test("a loss of the years before counts as soon as there is room")
    func carried() throws {
        let gain = try losses([1: 8_000], income: nil, carried: [1: 5_000])
        #expect(try words(gain?.allowed) == "1: -5000.00" && words(gain?.later) == "")
        let some = try losses([1: 3_000], income: 200_000, carried: [1: 5_000])
        #expect(try words(some?.allowed) == "1: -3000.00" && words(some?.later) == "1: 2000.00")
        let none = try losses([1: -3_000], income: 200_000, carried: [1: 5_000])
        #expect(try words(none?.allowed) == "1: 0.00" && words(none?.later) == "1: 8000.00")
    }

    @Test("a house without the limit keeps all of its loss, and helps no other one")
    func free() throws {
        let found = try losses([1: -40_000, 2: -6_000], income: 200_000, free: [1])
        #expect(try words(found?.allowed) == "1: -40000.00, 2: 0.00" && words(found?.later) == "2: 6000.00")
        #expect(try words(losses([1: -40_000], income: nil, free: [1])?.allowed) == "1: -40000.00")
        // Cents that cannot be divided stay with the last one.
        #expect(try words(losses([1: -1, 2: -1, 3: -1], income: 148_001, carried: [:])?.later) == "")
        #expect(try words(losses([1: -100, 2: -100, 3: -100], income: 149_600)?.later) == "1: 33.33, 2: 33.33, 3: 33.34")
    }
}
