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

    /// As the library of GnuCash 5.18 did it with the same entries: a side with a note stays, and so does one in "Orphan".
    @Test("a side of nothing in Imbalance goes")
    func idle() async throws {
        let url = try copy("broken"), ids = SeededIDGenerator(start: 5_000), store = try BookStore(url: url)
        try await store.repair(ids: ids)
        let bank = try #require(try await store.accounts().flatMap { [$0] + $0.children }.first { $0.name == "Bank" }).guid
        func all(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + all($0.children) } }
        let accounts = all(try await store.accounts()), food = try #require(accounts.first { $0.name == "Food" }).guid, spare = try #require(accounts.first { $0.name == "Imbalance-USD" }).guid
        func add(_ name: String, memo: String) async throws {
            func side(_ account: Guid, _ cents: Int64, _ memo: String = "") throws -> String {
                "<trn:split><split:id type=\"guid\">\(ids.guid().rawValue)</split:id>" + (memo.isEmpty ? "" : "<split:memo>\(memo)</split:memo>")
                    + "<split:reconciled-state>n</split:reconciled-state><split:value>\(cents)/100</split:value><split:quantity>\(cents)/100</split:quantity><split:account type=\"guid\">\(account.rawValue)</split:account></trn:split>"
            }
            var text = try #require(BookText.xml(of: Data(contentsOf: url)))
            let entry = "<gnc:transaction version=\"2.0.0\"><trn:id type=\"guid\">\(ids.guid().rawValue)</trn:id><trn:currency><cmdty:space>CURRENCY</cmdty:space><cmdty:id>USD</cmdty:id></trn:currency>"
                + "<trn:date-posted><ts:date>2026-05-01 10:59:00 +0000</ts:date></trn:date-posted><trn:date-entered><ts:date>2026-05-01 10:59:00 +0000</ts:date></trn:date-entered>"
                + "<trn:description>\(name)</trn:description><trn:splits>\(try side(bank, -500) + side(food, 500) + side(spare, 0, memo))</trn:splits></gnc:transaction>\n"
            let place = try #require(text.range(of: "<gnc:transaction version"))
            text.insert(contentsOf: entry, at: place.lowerBound)
            try Data(text.utf8).write(to: url)
        }
        await store.close()
        try await add("Tidy", memo: "")
        try await add("Told", memo: "why")
        let again = try BookStore(url: url)
        #expect(try await again.faults() == BookFaults(idle: 1))
        #expect(try await again.repair(ids: ids) == BookFaults(idle: 1))
        #expect(try await again.faults().isSound)
        await again.close()
        let found = try await entries(url)
        #expect(found["Tidy"]?.count == 2 && found["Told"]?.count == 3)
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
