// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// A book on a phone, in a folder of its own. It is the first moment of
/// June 16, 2027.
final class Phone: Sendable {
    let root: URL
    let books: PhoneBooks
    let clock = ManualClock(Date(timeIntervalSince1970: 1_813_104_000))
    let ids = SystemIDGenerator()
    let keys = FakeBankKeys()
    let bank = FakeBank()
    let when: WhenText

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("phone-\(UUID().uuidString)", isDirectory: true)
        books = PhoneBooks(root: root.appendingPathComponent("Books", isDirectory: true))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        when = WhenText(calendar: calendar, locale: Locale(identifier: "en_US"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var tools: LocalBook { LocalBook(books: books, transport: bank.transport, keys: keys, clock: clock, ids: ids, when: when) }

    /// Makes a GnuCash file the way a desktop would leave it, and adds it.
    @discardableResult
    func addBook(
        named name: String = "Alder Lane.gnucash", currency: BookCurrency = .usd, _ fill: @Sendable (BookStore, [String: Guid]) async throws -> Void = { _, _ in }
    ) async throws -> PhoneBook {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        try BookWriter.create(at: url, template: BookTemplates.by(id: "small-business"), currency: currency, ids: ids, overwrite: true)
        let store = try BookStore(url: url)
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let root = try await store.accounts()
        var byType: [String: Guid] = [:]
        for account in flat(root) where !account.placeholder && account.children.isEmpty {
            if byType[account.accountType] == nil { byType[account.accountType] = account.guid }
        }
        try await fill(store, byType)
        await store.close()
        return try await books.add(Data(contentsOf: url), named: name, clock: clock, ids: ids)
    }

    func post(
        _ store: BookStore, _ day: String, _ what: String, from: Guid, to: Guid, _ amount: Int64, link: String? = nil
    ) async throws {
        try await store.post(
            date: day, description: what,
            splits: [
                StoredSplit(accountGuid: to, value: try Money(num: amount, denom: 100)),
                StoredSplit(accountGuid: from, value: try Money(num: -amount, denom: 100)),
            ],
            receiptPath: link, ids: ids)
    }
}

func need(_ accounts: [String: Guid], _ type: String) throws -> Guid { try #require(accounts[type]) }
