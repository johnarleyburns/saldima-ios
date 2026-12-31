// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// What GnuCash 5.16 wrote into the same book, and what it showed.
@Suite("Rules of a book")
struct BookRulesTests {
    private func open(_ name: String = "reports") throws -> (BookStore, URL) {
        let book = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/\(name)-desktop.gnucash")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rules-\(UUID().uuidString).gnucash")
        try FileManager.default.copyItem(at: book, to: url)
        return (try BookStore(url: url), url)
    }

    private func text(_ url: URL) throws -> String {
        let file = try Data(contentsOf: url)
        return String(decoding: file.starts(with: [0x1f, 0x8b]) ? try Gzip.inflate(file) : file, as: UTF8.self).filter { !$0.isWhitespace }
    }

    @Test("they are kept where GnuCash keeps them, and leave the other options alone")
    func kept() async throws {
        let (store, url) = try open(), before = try text(url)
        #expect(try await store.rules() == BookRules())
        try await store.setRules(.init(lockDays: 30, numbersSides: true))
        await store.close()
        let after = try text(url)
        #expect(after.contains("<slot:key>DayThresholdforRead-OnlyTransactions(redline)</slot:key><slot:valuetype=\"double\">30</slot:value>"))
        #expect(after.contains("<slot:key>UseSplitActionFieldforNumber</slot:key><slot:valuetype=\"string\">t</slot:value>"))
        let again = try BookStore(url: url)
        #expect(try await again.rules() == BookRules(lockDays: 30, numbersSides: true))
        try await again.setRules(.init())
        #expect(try await again.rules() == BookRules())
        await again.close()
        #expect(try text(url).count == before.count)
    }

    @Test("thirty days ago is still open, and the day before is not")
    func days() {
        #expect(BookRules(lockDays: 30).firstOpenDay(on: "2026-12-31") == "2026-12-01" && BookRules().firstOpenDay(on: "2026-12-31") == nil)
    }

    @Test("a number goes to the side in the bank account")
    func numbers() async throws {
        let (store, url) = try open(), ids = SeededIDGenerator(start: 300)
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let all = flat(try await store.accounts()), bank = try #require(all.first { $0.name == "Bank" }?.guid), rent = try #require(all.first { $0.name == "Rent" }?.guid)
        let sides = [StoredSplit(accountGuid: rent, value: try Money(num: 500, denom: 100)), StoredSplit(accountGuid: bank, value: try Money(num: -500, denom: 100))]
        let old = try await store.post(date: "2026-12-30", description: "Before", splits: sides, number: "7", ids: ids)
        try await store.setRules(.init(numbersSides: true))
        let new = try await store.post(date: "2026-12-31", description: "Testing", splits: sides, number: "101", ids: ids)
        let numbers = [try await store.numberAndNotes(of: new).number, try await store.numberAndNotes(of: old).number]
        #expect(numbers == ["101", "7"])
        await store.close()
        let written = try text(url), entry = try #require(written.components(separatedBy: "<gnc:transactionversion=\"2.0.0\">").first { $0.contains(">Testing<") })
        #expect(!entry.contains("<trn:num>") && entry.components(separatedBy: "<split:action>101</split:action>").count == 2)
        #expect(entry.contains(bank.rawValue) && (entry.range(of: "101</split:action>")?.lowerBound ?? entry.startIndex) > (entry.range(of: rent.rawValue)?.lowerBound ?? entry.endIndex))

        let again = try BookStore(url: url)
        try await again.changeTransaction(old, date: "2026-12-30", description: "Before", number: "8")
        #expect(try await again.numberAndNotes(of: old).number == "8")
        try await again.changeTransaction(old, date: "2026-12-30", description: "Before", number: "")
        #expect(try await again.numberAndNotes(of: old).number == "")
        try await again.setRules(.init())
        #expect(try await again.numberAndNotes(of: new).number == "")
    }

    @Test("limits as GnuCash showed them")
    func limits() throws {
        func money(_ cents: Int64) throws -> Money { try Money(num: cents, denom: 100) }
        #expect(BalanceLimits(higher: try money(820_148)).place(of: try money(820_148)) == nil)
        #expect(BalanceLimits(higher: .zero).place(of: try money(70_050)) == .above)
        #expect(BalanceLimits(lower: try money(9_999_900)).place(of: try money(7_975)) == .below)
        #expect(BalanceLimits(higher: .zero, lower: .zero).place(of: try money(12_025)) == nil)
        #expect(BalanceLimits(lower: try money(-123)).place(of: try money(-123)) == nil)
        #expect(BalanceLimits(lower: try money(-100)).place(of: try money(-100_000)) == .below)
    }

    @Test("limits are written like GnuCash's own")
    func written() async throws {
        let (store, url) = try open()
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let current = try #require(flat(try await store.accounts()).first { $0.name == "Current" }), limits = BalanceLimits(higher: try Money(num: 8000, denom: 1), lower: try Money(num: 201, denom: 2), includesInside: true)
        let draft = AccountDraft(name: "Current", type: .asset, parentGuid: current.parentGuid)
        _ = try await store.saveAccount(current.guid, as: draft, unit: nil, notes: "", limits: limits, ids: SeededIDGenerator())
        await store.close()
        #expect(try text(url).contains("<slot:key>balance-limit</slot:key><slot:valuetype=\"frame\"><slot><slot:key>higher-value</slot:key><slot:valuetype=\"numeric\">8000/1</slot:value></slot><slot><slot:key>inlude-sub-accts</slot:key><slot:valuetype=\"string\">true</slot:value></slot><slot><slot:key>lower-value</slot:key><slot:valuetype=\"numeric\">201/2</slot:value></slot></slot:value></slot>"))
        let again = try BookStore(url: url)
        #expect(try await again.balanceLimits() == [current.guid: limits])
        _ = try await again.saveAccount(current.guid, as: draft, unit: nil, notes: "", ids: SeededIDGenerator())
        #expect(try await again.balanceLimits().isEmpty)
    }
}
