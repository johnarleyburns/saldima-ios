// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Invented entries of a small business. Today is June 16, 2027.
@Suite("What looks wrong in a book")
struct BookAuditTests {
    private static let ids = SeededIDGenerator(start: 9_000)
    private static let bank = ids.guid(), card = ids.guid(), loose = ids.guid(), rent = ids.guid(), food = ids.guid(), office = ids.guid(), sales = ids.guid(), drawing = ids.guid()
    private static let accounts: [Guid: BookAudit.Account] = [
        bank: .init(type: "BANK", isUnplaced: false), card: .init(type: "CREDIT", isUnplaced: false), loose: .init(type: "BANK", isUnplaced: true),
        rent: .init(type: "EXPENSE", isUnplaced: false), food: .init(type: "EXPENSE", isUnplaced: false), office: .init(type: "EXPENSE", isUnplaced: false),
        sales: .init(type: "INCOME", isUnplaced: false), drawing: .init(type: "EQUITY", isUnplaced: false),
    ]

    private func entry(_ day: String, _ words: String, _ cents: Int64, to: Guid, from: Guid = bank, state: String = "n", voided: Bool = false) throws -> StoredTransaction {
        try StoredTransaction(guid: Self.ids.guid(), date: day, description: words, splits: [
            StoredSplit(accountGuid: from, value: Money(num: -cents, denom: 100), guid: Self.ids.guid(), reconcileState: state),
            StoredSplit(accountGuid: to, value: Money(num: cents, denom: 100), guid: Self.ids.guid()),
        ], voided: voided)
    }

    private static func money(_ cents: Int64) -> Money? { try? Money(num: cents, denom: 100) }

    /// With enough in the bank, unless a test wants to see that. The bank was never reconciled here, which only one test is about.
    private func run(_ entries: [StoredTransaction], numbers: [Guid: String] = [:], opening: Bool = true, isBusiness: Bool = false) throws -> [AuditFinding] {
        let all = entries + (opening ? [try entry("2020-01-01", "Opening", -100_000_000, to: Self.sales)] : [])
        return try BookAudit(transactions: all.sorted { $0.date > $1.date }, accounts: Self.accounts, numbers: { numbers[$0] ?? "" }, today: "2027-06-16", isBusiness: isBusiness).run().filter { $0.kind != .notReconciled || $0.account != Self.bank }
    }

    private func monthly(_ words: String, _ cents: Int64, to: Guid, without gone: Set<Int> = [], months: ClosedRange<Int> = 1...12, day: String = "03") throws -> [StoredTransaction] {
        try months.filter { !gone.contains($0) }.map { try entry("2026-\($0 < 10 ? "0" : "")\($0)-\(day)", words, cents, to: to) }
            + (1...6).map { try entry("2027-0\($0)-\(day)", words, cents, to: to) }
    }

    @Test("a tidy book has nothing")
    func tidy() throws {
        #expect(try run(monthly("Harbor Offices", 81_000, to: Self.rent)).isEmpty)
        #expect(try run([]).isEmpty)
    }

    @Test("what lies in Imbalance, with the category that the same name has elsewhere")
    func unplaced() throws {
        let known = try (1...4).map { try entry("2027-0\($0)-09", "Paper House \($0)812", 2_000 + Int64($0), to: Self.office) }
        let lost = try entry("2027-05-09", "PAPER HOUSE 5511", 2_500, to: Self.loose), strange = try entry("2027-05-10", "Nobody", 700, to: Self.loose)
        let found = try run(known + [lost, strange])
        #expect(found.map(\.kind) == [.unplaced, .unplaced] && found.map(\.transaction) == [strange.guid, lost.guid])
        #expect(found.map(\.better) == [nil, Self.office] && found[1].amount == Self.money(2_500) && found[1].split == lost.splits[1].guid)
    }

    @Test("the same twice within three days, but no habit and nothing that the bank had twice")
    func twice() throws {
        let one = try entry("2027-05-09", "Hotel Linden", 18_900, to: Self.food, state: "c"), two = try entry("2027-05-11", "Hotel Linden", 18_900, to: Self.food)
        let found = try run([one, two])
        #expect(found.map(\.kind) == [.twice] && found.first?.transaction == two.guid && found.first?.other == one.guid)
        // The one that the bank had is right, also when it is the newer one.
        let typed = try entry("2027-05-09", "Hotel Linden", 18_900, to: Self.food), had = try entry("2027-05-11", "Hotel Linden", 18_900, to: Self.food, state: "y")
        #expect(try run([typed, had]).first { $0.kind == .twice }?.transaction == typed.guid)
        #expect(try run([entry("2027-05-09", "Hotel Linden", 18_900, to: Self.food, state: "c"), entry("2027-05-10", "Hotel Linden", 18_900, to: Self.food, state: "y")]).allSatisfy { $0.kind != .twice })
        #expect(try run([one, entry("2027-05-15", "Hotel Linden", 18_900, to: Self.food), entry("2027-05-10", "Hotel Linden", 18_901, to: Self.food), entry("2027-05-10", "Hotel Linden", 18_900, to: Self.food, voided: true)]).isEmpty)
        #expect(try run((1...9).map { try entry("2027-05-0\($0)", "Bus", 250, to: Self.food) }).isEmpty)
        #expect(try run([one, two] + (1...9).map { try entry("2027-05-1\($0)", "Hotel Linden", 5_000 + Int64($0), to: Self.food) }).isEmpty)
        #expect(try run([one, two], numbers: [one.guid: "101", two.guid: "102"]).isEmpty)
    }

    @Test("a month without the rent")
    func missing() throws {
        let found = try run(monthly("Harbor Offices", 81_000, to: Self.rent, without: [8]))
        #expect(found.map(\.kind) == [.missing] && found.first?.day == "2026-08-01" && found.first?.usual == Self.money(81_000) && found.first?.account == Self.rent)
        // It came in every month up to April, so May is late. June may still come.
        let late = try (1...12).map { try entry("2026-\($0 < 10 ? "0" : "")\($0)-12", "Harbor Offices", 81_000, to: Self.rent) } + (1...4).map { try entry("2027-0\($0)-12", "Harbor Offices", 81_000, to: Self.rent) }
        #expect(try run(late).map(\.day) == ["2027-05-01"])
        // What ended a long time ago has ended, and what comes now and then is not late.
        #expect(try run((1...12).map { try entry("2025-\($0 < 10 ? "0" : "")\($0)-12", "Old Office", 81_000, to: Self.rent) }).isEmpty)
        #expect(try run([1, 3, 4, 7, 9, 12].map { try entry("2026-\($0 < 10 ? "0" : "")\($0)-12", "Stamps", 900, to: Self.office) }).isEmpty)
    }

    @Test("one in another category than all others, and one that is much larger")
    func strange() throws {
        let usual = try monthly("Corner Bakery", 1_500, to: Self.food), odd = try entry("2027-04-20", "Corner Bakery", 1_600, to: Self.office), large = try entry("2027-04-21", "Corner Bakery", 15_000, to: Self.food)
        let found = try run(usual + [odd, large])
        #expect(found.map(\.kind) == [.misplaced, .unusual] && found.map(\.transaction) == [odd.guid, large.guid])
        #expect(found[0].better == Self.food && found[0].account == Self.office && found[1].usual == Self.money(1_500))
        // Money back is not money spent.
        #expect(try run(usual + [entry("2027-04-20", "Corner Bakery", -90_000, to: Self.office)]).isEmpty)
    }

    @Test("private things in the books of a business")
    func personal() throws {
        let films = try [entry("2027-03-02", "NETFLIX.COM 8812", 1_549, to: Self.office), entry("2027-04-02", "Netflix.com", 1_549, to: Self.office)]
        let taken = try [entry("2027-02-01", "Oak School", 90_000, to: Self.drawing), entry("2027-03-01", "Oak School", 90_000, to: Self.drawing)], slip = try entry("2027-05-01", "Oak School", 90_000, to: Self.office)
        let paper = try entry("2027-05-05", "Paper House", 2_000, to: Self.office)
        #expect(try run(films + taken + [slip, paper]).isEmpty)
        let found = try run(films + taken + [slip, paper], isBusiness: true)
        #expect(found.map(\.kind) == [.personal, .personal])
        #expect(found[0].transaction == slip.guid && found[0].split == slip.splits[1].guid && found[0].better == Self.drawing && found[0].count == 1)
        #expect(found[1].count == 2 && found[1].split == nil && found[1].amount?.normalized() == Self.money(3_098)?.normalized())
        // It keeps its name when the shop comes again.
        #expect(try run(films + [entry("2027-05-02", "Netflix.com", 1_549, to: Self.office)], isBusiness: true).map(\.key) == [found[1].key])
        // A name is more than some letters in a word.
        #expect(try run([entry("2027-05-02", "Zarathustra Books", 1_549, to: Self.office), entry("2027-05-02", "Trader Joe's #552", 1_549, to: Self.drawing)], isBusiness: true).isEmpty)
        #expect(PrivateShops.has("trader joe's"))
    }

    @Test("below zero, far ahead, and what no statement had")
    func places() throws {
        let poor = try run([entry("2027-05-09", "Hotel Linden", 18_900, to: Self.food)], opening: false)
        #expect(poor.map(\.kind) == [.belowZero] && poor.first?.amount?.normalized() == Self.money(-18_900)?.normalized() && poor.first?.account == Self.bank)
        #expect(try run([entry("2072-05-09", "Hotel Linden", 18_900, to: Self.food)]).map(\.kind) == [.future])
        #expect(try run([entry("2027-07-01", "Hotel Linden", 18_900, to: Self.food)]).isEmpty)

        let old = try entry("2027-01-09", "Lost check", 4_200, to: Self.office, from: Self.card)
        let held = try (1...5).flatMap { month in try (1...2).map { try entry("2027-0\(month)-1\($0)", "Shop \("abcdefghijk".dropFirst(month * 2 + $0 - 2).prefix(1))", 900 + Int64(month), to: Self.office, from: Self.card, state: "y") } }
        #expect(try run(held + [old]).map(\.kind) == [.leftOver])
        // Ten entries on the card, and never held against a statement.
        let never = try held.map { one in try entry(one.date, one.description, 900, to: Self.office, from: Self.card) }
        let found = try run(never)
        #expect(found.map(\.kind) == [.notReconciled] && found.first?.account == Self.card && found.first?.day == nil)
    }

    @Test("a finding keeps its name, and the same book gives the same answer")
    func stable() throws {
        let entries = try monthly("Harbor Offices", 81_000, to: Self.rent, without: [8]) + [entry("2027-05-09", "Nobody", 700, to: Self.loose)]
        let one = try run(entries), two = try run(entries.shuffled())
        #expect(one == two && Set(one.map(\.key)).count == one.count)
    }

    @Test("a whole year of a business is looked through, and sides move together or not at all")
    func book() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audit-\(UUID().uuidString).gnucash")
        defer { try? FileManager.default.removeItem(at: url) }
        try BookImporter.materialize(XMLBookReader.read(at: root.appendingPathComponent("Fixtures/books/gronewald-gl-2023-01.gnucash")), at: url, ids: SeededIDGenerator())
        let store = try BookStore(url: url)
        let found = try await store.audit(today: "2024-01-31") { $0.hasPrefix("Imbalance") }
        // A shop that sells the same things every day is not full of mistakes.
        #expect(found.count < 10 && Set(found.map(\.key)).count == found.count, "\(found.count)")

        let all = try await store.transactions(), names = Dictionary(uniqueKeysWithValues: all.map { ($0.guid, $0) })
        let one = try #require(all.first { $0.splits.count == 2 && $0.splits[0].guid != nil }), side = one.splits[0], id = try #require(side.guid), other = one.splits[1].accountGuid
        await #expect(throws: JournalError.self) { try await store.move([(one.guid, id, other), (one.guid, Self.bank, other)]) }
        #expect(try await store.transactions() == all)
        try await store.move([(one.guid, id, other)])
        let after = try #require(try await store.transactions().first { $0.guid == one.guid }?.splits.first { $0.guid == id })
        #expect(after.accountGuid == other && after.value == side.value && after.memo == side.memo && names.count == all.count)
        await store.close()
    }
}
