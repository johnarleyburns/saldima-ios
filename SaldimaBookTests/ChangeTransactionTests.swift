// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// A purchase as desktop GnuCash writes it, with everything on it that the app
/// does not show, and one that an invoice wrote.
@Suite("Changing a transaction")
struct ChangeTransactionTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("change-\(UUID().uuidString)")
    private let ids = SeededIDGenerator(start: 500)
    private let purchase = Guid("aaaa0000000000000000000000000001")!
    private let invoice = Guid("aaaa0000000000000000000000000002")!
    private let bankSide = Guid("bbbb0000000000000000000000000001")!
    private let shopSide = Guid("bbbb0000000000000000000000000002")!

    private struct Book { let url: URL, store: BookStore, bank: Guid, food: Guid, fuel: Guid }

    private func book() async throws -> Book {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("book.gnucash")
        try BookWriter.create(at: url, template: BookTemplates.personal, ids: ids)
        let first = try BookStore(url: url)
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let accounts = flat(try await first.accounts()).filter { !$0.placeholder && $0.children.isEmpty }
        await first.close()
        let bank = try #require(accounts.first { $0.accountType == "BANK" }).guid
        let spending = accounts.filter { $0.accountType == "EXPENSE" }.map(\.guid)
        func transaction(_ id: Guid, _ slots: String, _ one: String, _ two: String) -> String {
            """
            <gnc:transaction version="2.0.0"><trn:id type="guid">\(id)</trn:id>\
            <trn:currency><cmdty:space>CURRENCY</cmdty:space><cmdty:id>USD</cmdty:id></trn:currency><trn:num>1042</trn:num>\
            <trn:date-posted><ts:date>2026-03-04 10:59:00 +0000</ts:date></trn:date-posted>\
            <trn:date-entered><ts:date>2026-03-05 18:01:02 +0000</ts:date></trn:date-entered>\
            <trn:description>Corner Shop</trn:description><trn:slots>\(slots)</trn:slots><trn:splits>\
            <trn:split><split:id type="guid">\(one)</split:id><split:memo>card 12</split:memo>\
            <split:reconciled-state>y</split:reconciled-state>\
            <split:reconcile-date><ts:date>2026-03-31 10:59:00 +0000</ts:date></split:reconcile-date>\
            <split:value>-4000/100</split:value><split:quantity>-4000/100</split:quantity>\
            <split:account type="guid">\(bank)</split:account></trn:split>\
            <trn:split><split:id type="guid">\(two)</split:id><split:reconciled-state>n</split:reconciled-state>\
            <split:value>4000/100</split:value><split:quantity>4000/100</split:quantity>\
            <split:account type="guid">\(spending[0])</split:account></trn:split></trn:splits></gnc:transaction>
            """
        }
        func slot(_ key: String, _ value: String) -> String {
            "<slot><slot:key>\(key)</slot:key><slot:value type=\"string\">\(value)</slot:value></slot>"
        }
        let day = "<slot><slot:key>date-posted</slot:key><slot:value type=\"gdate\"><gdate>2026-03-04</gdate></slot:value></slot>"
        let xml = try #require(BookText.xml(of: Data(contentsOf: url))).replacing(
            "</gnc:book>",
            with: transaction(
                purchase, day + slot("notes", "for the office") + slot("made-by/another-tool", "keep me"),
                bankSide.rawValue, shopSide.rawValue)
                + transaction(
                    invoice, day + slot("trans-read-only", "Generated from an invoice."),
                    "bbbb0000000000000000000000000003", "bbbb0000000000000000000000000004")
                + "</gnc:book>")
        try Data(xml.utf8).write(to: url)
        return Book(url: url, store: try BookStore(url: url), bank: bank, food: spending[0], fuel: spending[1])
    }

    private func xml(_ book: Book, _ id: Guid) throws -> String {
        let all = try #require(BookText.xml(of: Data(contentsOf: book.url)))
        return try #require(all.components(separatedBy: "<gnc:transaction ").first { $0.contains(id.rawValue) })
    }

    @Test("a new description leaves every other thing as it was")
    func description() async throws {
        let book = try await book()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await book.store.changeTransaction(purchase, date: "2026-03-04", description: "Tom & Ann's")
        let after = try xml(book, purchase)
        #expect(after.contains("Tom &amp; Ann"))
        for kept in [
            "2026-03-04 10:59:00", "2026-03-05 18:01:02", ">1042<", "for the office", "keep me", "card 12",
            ">y<", "2026-03-31 10:59:00", ">-4000/100<",
        ] { #expect(after.contains(kept), "\(kept) is gone") }
    }

    @Test("another day is moved in both places where GnuCash keeps it")
    func day() async throws {
        let book = try await book()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await book.store.changeTransaction(purchase, date: "2026-02-27", description: "Corner Shop")
        let after = try xml(book, purchase)
        #expect(after.contains("2026-02-27 10:59:00 +0000") && after.contains(">2026-02-27<"))
        #expect(!after.contains("2026-03-04"))
        #expect(after.contains("for the office") && after.contains(">y<"))
        #expect(try await BookStore(url: book.url).transactions().first { $0.guid == purchase }?.date == "2026-02-27")
    }

    @Test("another category leaves the bank's side reconciled; another amount does not")
    func splits() async throws {
        let book = try await book()
        defer { try? FileManager.default.removeItem(at: folder) }
        func change(_ cents: Int64, to account: Guid) async throws -> StoredTransaction {
            try await book.store.changeTransaction(purchase, date: "2026-03-04", description: "Corner Shop", splits: [
                SplitChange(guid: shopSide, accountGuid: account, value: try Money(num: cents, denom: 100)),
                SplitChange(guid: bankSide, accountGuid: book.bank, value: try Money(num: -cents, denom: 100)),
            ])
            return try #require(try await BookStore(url: book.url).transactions().first { $0.guid == purchase })
        }
        let moved = try await change(40_00, to: book.fuel)
        #expect(moved.splits.map(\.accountGuid) == [book.bank, book.fuel])
        #expect(moved.splits.map(\.reconcileState) == ["y", "n"])
        #expect(moved.splits[0].memo == "card 12")
        let other = try await change(41_50, to: book.fuel)
        #expect(other.splits.map(\.value.num) == [-41_50, 41_50])
        #expect(other.splits.map(\.guid) == [bankSide, shopSide])
        #expect(other.splits.map(\.reconcileState) == ["n", "n"] && other.splits[0].reconcileDate == nil)
        #expect(try xml(book, purchase).contains("<split:quantity>-4150/100<"))
    }

    @Test("what would break the book is refused, and nothing is written")
    func refusals() async throws {
        let book = try await book()
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try Data(contentsOf: book.url)
        let one = SplitChange(guid: shopSide, accountGuid: book.food, value: try Money(num: 1, denom: 100))
        await #expect(throws: JournalError.unbalanced) {
            try await book.store.changeTransaction(purchase, date: "2026-03-04", description: "x", splits: [one])
        }
        await #expect(throws: JournalError.invalidDate) {
            try await book.store.changeTransaction(purchase, date: "March 4", description: "x")
        }
        await #expect(throws: JournalError.readOnly(invoice)) {
            try await book.store.changeTransaction(invoice, date: "2026-03-04", description: "x")
        }
        await #expect(throws: JournalError.unknownTransaction(bankSide)) {
            try await book.store.changeTransaction(bankSide, date: "2026-03-04", description: "x")
        }
        #expect(try Data(contentsOf: book.url) == before)
    }

    @Test("sides come and go, and what else is written on it changes only when asked")
    func sides() async throws {
        let book = try await book()
        defer { try? FileManager.default.removeItem(at: folder) }
        let new = Guid("dddd0000000000000000000000000001")!
        try await book.store.changeTransaction(
            purchase, date: "2026-03-04", description: "Corner Shop",
            splits: [SplitChange(guid: shopSide, accountGuid: book.food, value: try Money(num: 30_00, denom: 100), memo: "food")],
            adding: [StoredSplit(accountGuid: book.fuel, value: try Money(num: 10_00, denom: 100), guid: new, memo: "fuel")],
            number: "7")
        let three = try #require(try await BookStore(url: book.url).transactions().first { $0.guid == purchase })
        #expect(three.splits.map(\.guid) == [bankSide, shopSide, new] && three.splits.map(\.memo) == ["card 12", "food", "fuel"])
        #expect(three.splits[0].reconcileState == "y")
        #expect(try xml(book, purchase).contains("<trn:num>7<") && xml(book, purchase).contains("for the office"))

        try await book.store.changeTransaction(
            purchase, date: "2026-03-04", description: "Corner Shop",
            splits: [SplitChange(guid: new, accountGuid: book.fuel, value: try Money(num: 40_00, denom: 100), memo: "")],
            removing: [shopSide], number: "", notes: "")
        let after = try xml(book, purchase)
        #expect(!after.contains(shopSide.rawValue) && !after.contains("trn:num") && !after.contains("for the office"))
        #expect(!after.contains(">fuel<") && after.contains("keep me") && after.contains("card 12"))
        await #expect(throws: JournalError.tooFewSplits) {
            try await book.store.changeTransaction(purchase, date: "2026-03-04", description: "x", removing: [new])
        }
        await #expect(throws: JournalError.unbalanced) {
            try await book.store.changeTransaction(
                purchase, date: "2026-03-04", description: "x",
                adding: [StoredSplit(accountGuid: book.food, value: try Money(num: 1, denom: 100), guid: shopSide)])
        }
    }

    @Test("a new entry says its day the way GnuCash does, so it is the same day in America")
    func written() async throws {
        let book = try await book()
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = Guid("cccc0000000000000000000000000001")!
        func post() async throws {
            _ = try await book.store.post(
                date: "2026-04-01", description: "Rent",
                splits: [
                    StoredSplit(accountGuid: book.food, value: try Money(num: 5, denom: 100)),
                    StoredSplit(accountGuid: book.bank, value: try Money(num: -5, denom: 100)),
                ],
                as: id, ids: ids)
        }
        try await post()
        let after = try xml(book, id)
        #expect(after.contains("2026-04-01 10:59:00 +0000") && after.contains("<gdate>2026-04-01</gdate>"))
        await #expect(throws: JournalError.alreadyPosted(id)) { try await post() }
    }
}
