// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

@Suite("Check and repair")
struct BookRepairTests {
    private struct Answer: Decodable {
        let changes: [[String]]
        let entries: [String: [[String]]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func copy(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("repair-\(UUID().uuidString).gnucash")
        try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/\(name)-desktop.gnucash")).write(to: url)
        return url
    }

    private func entries(_ url: URL) async throws -> [String: [[String]]] {
        let store = try BookStore(url: url)
        var names: [Guid: String] = [:]
        func visit(_ accounts: [Account]) { for one in accounts { names[one.guid] = one.name; visit(one.children) } }
        visit(try await store.accounts())
        var found: [String: [[String]]] = [:]
        for one in try await store.transactions() {
            found[one.description] = one.splits.map { side in
                let quantity = side.quantity ?? side.value
                return [names[side.accountGuid] ?? "?", "\(side.value.num)/\(side.value.denom)", "\(quantity.num)/\(quantity.denom)"]
            }.sorted { $0.joined() < $1.joined() }
        }
        await store.close()
        return found
    }

    /// As desktop GnuCash 5.16 did it, but for one entry of which it loses two sides.
    @Test("the same repairs as in GnuCash")
    func desktop() async throws {
        let answers = try JSONDecoder().decode([Answer].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/repair.json")))
        #expect(answers.count == 2)
        let url = try copy("broken"), ids = SeededIDGenerator(start: 5_000)
        for (answer, faults) in zip(answers, [BookFaults(unbalanced: 4, lost: 2, uneven: 1, empty: 1), BookFaults(unbalanced: 2)]) {
            if !answer.changes.isEmpty {
                var text = try #require(BookText.xml(of: Data(contentsOf: url)))
                for change in answer.changes { text = text.replacingOccurrences(of: change[0], with: change[1]) }
                try Data(text.utf8).write(to: url)
            }
            let store = try BookStore(url: url)
            #expect(try await store.faults() == faults)
            #expect(try await store.repair(ids: ids) == faults)
            #expect(try await store.faults().isSound)
            await store.close()
            var found = try await entries(url), wanted = answer.entries
            #expect(found.removeValue(forKey: "Food for a party") == [["Bank", "-10000/100", "-10000/100"], ["Food", "8810/100", "8810/100"], ["Orphan-USD", "1190/100", "1190/100"]])
            wanted["Food for a party"] = nil
            #expect(Set(found.keys) == Set(wanted.keys))
            for (words, sides) in wanted { #expect(found[words].map { $0.map(Self.plain).sorted() } == sides.map(Self.plain).sorted(), "\(words)") }
        }
    }

    /// "4000.00" is 4000/1 and 400000/100.
    private static func plain(_ side: [String]) -> String {
        side.map { part in
            let pieces = part.split(separator: "/")
            guard pieces.count == 2, let num = Double(pieces[0]), let denom = Double(pieces[1]) else { return part }
            return String(num / denom)
        }.joined(separator: " ")
    }

    @Test("a sound book stays as it is", arguments: ["close", "currency", "business", "portfolio", "lots", "average", "schedule", "tax", "currency-business"])
    func sound(_ name: String) async throws {
        let url = try copy(name), before = try Data(contentsOf: url), store = try BookStore(url: url)
        #expect(try await store.repair(ids: SeededIDGenerator(start: 1)).isSound)
        await store.close()
        #expect(try Data(contentsOf: url) == before)
    }
}
