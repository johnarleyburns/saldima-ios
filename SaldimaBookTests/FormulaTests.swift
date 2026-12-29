// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 made of formulas, and of the plans in `formula-desktop.gnucash`, from scripts/formula-answers.py.
@Suite("Formulas in scheduled transactions")
struct FormulaTests {
    private struct Answers: Decodable {
        struct One: Decodable {
            let text: String
            let `is`: [Int64]?
        }

        struct Asked: Decodable {
            let plan: String
            let day: String
            let count: Int
            let asks: [String]
            let isPostponed: Bool
        }

        struct Entered: Decodable {
            struct Side: Decodable, Equatable, Comparable {
                let account: String
                let num, denom: Int64

                init(account: String, num: Int64, denom: Int64) { (self.account, self.num, self.denom) = (account, num, denom) }

                init(from decoder: any Decoder) throws {
                    var values = try decoder.unkeyedContainer()
                    (account, num, denom) = (try values.decode(String.self), try values.decode(Int64.self), try values.decode(Int64.self))
                }

                static func < (one: Side, other: Side) -> Bool { (one.account, one.num) < (other.account, other.num) }
            }

            let plan: String
            let day: String
            let sides: [Side]
        }

        let letters: [String: [Int64]]
        let formulas: [One]
        let values: [String: [Int64]]
        let asked: [Asked]
        let entered: [Entered]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func answers() throws -> Answers {
        try JSONDecoder().decode(Answers.self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/formulas.json")))
    }

    @Test("each formula comes to what GnuCash says")
    func values() throws {
        let answers = try answers()
        #expect(answers.formulas.count > 800)
        let letters = answers.letters.mapValues { ReportBook.Ratio(num: Int128($0[0]), denom: Int128($0[1])) }
        for one in answers.formulas {
            let mine: ReportBook.Ratio?
            do {
                mine = try Formula(one.text).value(letters)
            } catch FormulaError.unknown {
                // GnuCash takes zero here, and asks before it comes to this.
                #expect(one.is == [0, 1] || one.text == "a+A", "\(one.text)")
                continue
            } catch {
                mine = nil
            }
            // GnuCash forgets half of it when a bracket is missing.
            let isOpen = one.text.count { $0 == "(" } != one.text.count { $0 == ")" }
            let right = isOpen ? nil : one.is.map { ReportBook.Ratio(num: Int128($0[0]), denom: Int128($0[1])) }
            // In very long ones GnuCash rounds what is between.
            if let mine, let right, right.denom > 1_000_000_000_000 {
                #expect(abs(mine.approximate - right.approximate) <= abs(right.approximate) * 1e-12, "\(one.text)")
            } else {
                #expect(mine == right, "\(one.text)")
            }
        }
    }

    @Test("a comma may stand before the cents")
    func commas() throws {
        func cents(_ text: String, _ hasDecimalComma: Bool) throws -> String { try Formula(text, hasDecimalComma: hasDecimalComma).value([:]).money(cents: 100).formatted(fraction: 100) }
        for (text, american, german) in [
            ("1,234.50", "1234.50", "1234.50"), ("1.234,50", "1234.50", "1234.50"), ("1,234", "1234.00", "1.23"), ("1.234", "1.23", "1234.00"),
            ("25,50 * 2", "51.00", "51.00"), ("25.50 * 2", "51.00", "51.00"), ("1.234.567", "1234567.00", "1234567.00"), ("1,234,567", "1234567.00", "1234567.00"),
        ] {
            #expect(try cents(text, false) == american, "\(text)")
            #expect(try cents(text, true) == german, "\(text)")
        }
    }

    private func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }

    private func opened() throws -> (store: BookStore, url: URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("formula-\(UUID().uuidString).gnucash")
        try FileManager.default.copyItem(at: Self.root.appendingPathComponent("Fixtures/books/formula-desktop.gnucash"), to: url)
        return (try BookStore(url: url), url)
    }

    @Test("what a plan asks for and what it enters is the same as in GnuCash")
    func plans() async throws {
        let answers = try answers(), (store, url) = try opened(), ids = SystemIDGenerator()
        defer { try? FileManager.default.removeItem(at: url) }
        let plans = try await store.scheduledTransactions(), due = try await store.dueScheduledInstances(asOf: "2026-04-30")
        // GnuCash enters "2 ^ 3" as nothing, and puts the other side into Imbalance.
        let closed: Set = ["Broken"]
        // It also asks for a rate each time. Here the book has to know one.
        func ref(_ code: String) -> CommodityRef { .init(space: "CURRENCY", id: code) }
        _ = try await store.createPrice(.init(commodity: ref("EUR"), currency: ref("USD"), date: "2026-01-01", type: "last", value: Money(num: 5, denom: 4)), ids: ids)
        #expect(Set(plans.filter { !$0.canEnter }.map(\.name)) == closed)
        #expect(plans.count == 19 && plans.first { $0.name == "Hours" }?.asks == ["extra", "hours"] && plans.first { $0.name == "Loan" }?.text == "Loan")
        let letters = answers.values.mapValues { "\($0[0]) / \($0[1])" }
        for one in answers.asked where !closed.contains(one.plan) {
            // While one is postponed, GnuCash 5.16 offers the ones after it again, though they are entered.
            if one.plan == "Postponed", !one.isPostponed { continue }
            let plan = try #require(plans.first { $0.name == one.plan })
            let mine = try #require(due.first { $0.scheduledTransactionGuid == plan.guid && $0.date == one.day }, "\(one)")
            #expect(mine.count == one.count && mine.isPostponed == one.isPostponed && plan.asks == one.asks.filter { !$0.contains("->") }, "\(one)")
            let entry = try await store.approveScheduledInstance(plan.guid, date: one.day, letters: letters.filter { plan.asks.contains($0.key) }, ids: ids)
            guard !one.isPostponed else { continue }
            let right = try #require(answers.entered.first { $0.plan == one.plan && $0.day == one.day })
            let names = Dictionary(uniqueKeysWithValues: flat(try await store.accounts()).map { ($0.guid, $0.name) })
            let made = try #require(try await store.transactions().first { $0.guid == entry })
            let sides = made.splits.map { ($0.accountGuid, $0.value.normalized()) }.map { Answers.Entered.Side(account: names[$0.0] ?? "?", num: $0.1.num, denom: $0.1.denom) }.sorted()
            let theirs = try right.sides.map { side in
                let money = try Money(num: side.num, denom: side.denom).normalized()
                return Answers.Entered.Side(account: side.account, num: money.num, denom: money.denom)
            }
            #expect(sides == theirs.sorted { ($0.account, $0.num) < ($1.account, $1.num) }, "\(one)")
        }
        let left = try await store.dueScheduledInstances(asOf: "2026-04-30").filter { one in !closed.contains(one.name) }
        #expect(left.isEmpty)
        let postponed = try #require(plans.first { $0.name == "Postponed" })
        let made = try await store.transactions().filter { $0.description == "Postponed" }
        #expect(made.map { String($0.date.prefix(10)) } == ["2026-03-05"] && made.first?.splits.contains { $0.value.normalized() == (try? Money(num: 375, denom: 100).normalized()) } == true)
        // The ones after it were entered already, and it does not go back to them.
        #expect(try await store.scheduledTransaction(postponed.guid)?.last == "2026-04-05")
        #expect(try await store.scheduledTransaction(postponed.guid)?.instanceCount == 5)
        await store.close()
        let again = try BookStore(url: url)
        #expect(try await again.dueScheduledInstances(asOf: "2026-04-30").allSatisfy { closed.contains($0.name) })
        await again.close()
    }

    @Test("what needs no answer is entered by itself, and the rest waits")
    func byThemselves() async throws {
        let (store, url) = try opened()
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await store.processDueScheduledTransactions(asOf: "2026-04-30", ids: SystemIDGenerator())
        #expect(try await store.transactions().filter { $0.description.hasPrefix("Itself") }.map(\.description) == Array(repeating: "Itself", count: 4))
        #expect(try await store.dueScheduledInstances(asOf: "2026-04-30").contains { $0.name == "Itself, but asks" })
        let asks = try #require(try await store.scheduledTransactions().first { $0.name == "Power" })
        await #expect(throws: FormulaError.unknown("bill")) { try await store.approveScheduledInstance(asks.guid, date: "2026-01-05", ids: SystemIDGenerator()) }
        // What is planned has the right number each time, and nothing where somebody has to be asked.
        let ahead = try await store.plannedEntries(from: "2026-04-01", to: "2026-04-30")
        func amount(_ name: String) -> [Money] { ahead.filter { $0.name == name }.flatMap(\.sides).map(\.value).filter { $0.num > 0 }.map { $0.normalized() } }
        #expect(try amount("Growing") == [Money(num: 110, denom: 1)] && amount("Power").isEmpty)
        await store.close()
    }
}
