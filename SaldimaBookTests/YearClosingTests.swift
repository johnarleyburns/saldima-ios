// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

@Suite("Closing a year")
struct YearClosingTests {
    private struct Answer: Decodable {
        struct Entry: Decodable {
            let day: String, words: String, currency: String, closing: String?
            let sides: [[String]]
        }

        let day: String, income: String, expense: String, words: String
        let accounts: [[String]]
        let entries: [Entry]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func copy() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("close-\(UUID().uuidString).gnucash")
        try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/close-desktop.gnucash")).write(to: url)
        return url
    }

    /// Of every account, "Equity:Earned" and what it is kept in.
    private func accounts(_ store: BookStore) async throws -> [Guid: (path: String, type: String, about: String, unit: String)] {
        var found: [Guid: (path: String, type: String, about: String, unit: String)] = [:]
        func visit(_ accounts: [Account], _ above: String) async throws {
            for one in accounts {
                let path = one.accountType == "ROOT" ? "" : (above.isEmpty ? one.name : above + ":" + one.name)
                if one.accountType != "ROOT" { found[one.guid] = (path, one.accountType, one.description, try await store.details(ofAccount: one.guid).unit) }
                try await visit(one.children, path)
            }
        }
        try await visit(try await store.accounts(), "")
        return found
    }

    /// Four closings, one after the other, as desktop GnuCash 5.16 made them.
    @Test("the same entries and accounts as in GnuCash")
    func desktop() async throws {
        let answers = try JSONDecoder().decode([Answer].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/close.json")))
        #expect(answers.count == 4)
        let url = try copy(), ids = SeededIDGenerator(start: 5_000)
        for answer in answers {
            // Read anew each time, so that what is compared is what was written.
            let store = try BookStore(url: url), before = try await accounts(store), old = Set(try await store.transactions().map(\.guid))
            let income = try #require(before.first { $0.value.path == answer.income }?.key), expense = try #require(before.first { $0.value.path == answer.expense }?.key)
            let made = try await store.closeYear(on: answer.day, income: income, expenses: expense, words: answer.words, ids: ids)
            #expect(made == answer.entries.count)
            await store.close()

            let again = try BookStore(url: url), after = try await accounts(again), marked = try await again.closingTransactions()
            #expect(after.filter { before[$0.key] == nil }.map { [$0.value.path, $0.value.type, $0.value.about, $0.value.unit] }.sorted { $0[0] < $1[0] } == answer.accounts)
            var entries: [String] = []
            for one in try await again.transactions() where !old.contains(one.guid) {
                #expect(marked.contains(one.guid) && one.date.hasPrefix(answer.day) && one.description == answer.words)
                let sides = one.splits.map { side in
                    let quantity = side.quantity ?? side.value
                    return [after[side.accountGuid]?.path ?? "", "\(side.value.num)/\(side.value.denom)", "\(quantity.num)/\(quantity.denom)"].joined(separator: " ")
                }
                entries.append((sides.sorted() + [try await again.currency(of: one.guid) ?? ""]).joined(separator: "; "))
            }
            #expect(entries.sorted() == answer.entries.map { ($0.sides.map { $0.joined(separator: " ") }.sorted() + [$0.currency]).joined(separator: "; ") }.sorted())
            // Nothing is left to close, and the next one starts where this one went.
            let now = try await again.yearClosing(on: answer.day)
            #expect(now.parts.isEmpty && now.past.first?.day == answer.day && now.past.first?.words == answer.words)
            #expect(now.past.first?.income == (answer.entries.contains { $0.sides.contains { $0[0].hasPrefix("Income") } } ? income : nil))
            #expect(now.past.first?.expenses == (answer.entries.contains { $0.sides.contains { $0[0].hasPrefix("Expenses") } } ? expense : nil))
            await again.close()
        }
    }

    @Test("what it would move, and taking it back")
    func undone() async throws {
        let url = try copy(), store = try BookStore(url: url), names = try await accounts(store)
        func account(_ path: String) throws -> Guid { try #require(names.first { $0.value.path == path }?.key) }
        let before = try await store.transactions().map(\.guid), closing = try await store.yearClosing(on: "2025-12-31")
        #expect(closing.parts.map { [$0.isIncome ? "in" : "out", $0.currency, "\($0.total.num)/\($0.total.denom)", "\($0.accounts.count)"] } == [
            ["in", "USD", "-501234/100", "2"], ["in", "EUR", "-85050/100", "1"], ["out", "USD", "10500/100", "3"], ["out", "EUR", "32000/100", "1"], ["out", "JPY", "1200/1", "1"]])
        #expect(closing.past.isEmpty)
        let earned = try account("Equity:Earned"), bank = try account("Assets:Bank")
        await #expect(throws: YearClosingError.notEquity) { try await store.closeYear(on: "2025-12-31", income: earned, expenses: bank, words: "", ids: SeededIDGenerator(start: 1)) }
        await #expect(throws: YearClosingError.nothingToClose) { try await store.closeYear(on: "2024-01-01", income: earned, expenses: earned, words: "", ids: SeededIDGenerator(start: 1)) }
        #expect(try await store.transactions().map(\.guid) == before)
        try await store.closeYear(on: "2025-12-31", income: earned, expenses: earned, words: "Done", ids: SeededIDGenerator(start: 9_000))
        #expect(try await store.transactions().count == before.count + 5)
        try await store.reopenYear(closedOn: "2025-12-31")
        #expect(try await store.transactions().map(\.guid) == before)
        #expect(try await store.yearClosing(on: "2025-12-31").parts == closing.parts)
        await #expect(throws: YearClosingError.nothingToClose) { try await store.reopenYear(closedOn: "2025-12-31") }
    }
}
