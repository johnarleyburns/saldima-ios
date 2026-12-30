// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// The phone and a desktop take turns with one file.
@MainActor
@Suite("In step with a file")
struct FileLinkTests {
    private let phone = Phone()
    private let keychain = FakeKeychain()
    private let files = FakeCacheFiles()
    private let outside = FakeOutsideFile()
    private let place = URL(fileURLWithPath: "/iCloud/Alder Lane.gnucash")

    private func launch() async -> AppModel {
        let cryptography = FakeCryptography()
        let app = AppModel(
            parts: AppParts(
                books: phone.books, transport: phone.bank.transport, bankKeys: phone.keys,
                vault: GuardedVault(keychain: keychain, cryptography: cryptography), files: files, outsideFile: outside,
                backupFolder: FakeBackupFolder(), backupPassword: FakeBackupPassword(),
                assistantSecret: FakeAssistantSecret(), quoteSecret: FakeAssistantSecret(), pause: {}, pages: FakePages(), cryptography: cryptography,
                clock: phone.clock, ids: phone.ids, when: phone.when, passwordWork: 1),
            sourceCommit: "abc123")
        await app.start()
        return app
    }

    private func session(_ app: AppModel) throws -> Session {
        if case .open(let session) = app.screen { return session }
        throw ClientError.badReply
    }

    /// A book from a desktop, opened here and kept in step.
    private func linked(plain: Bool = false) async throws -> AppModel {
        let desktop = Phone()
        let book = try await desktop.addBook { store, accounts in
            try await desktop.post(
                store, "2027-01-05", "Sale", from: try need(accounts, "INCOME"), to: try need(accounts, "BANK"), 500_00)
        }
        var file = try Data(contentsOf: desktop.books.file(of: book.id))
        if plain { file = try desktop.books.plain(file) }
        await outside.set(file)
        let app = await launch()
        await app.open(file, named: "Alder Lane.gnucash", from: place)
        #expect(app.link.offer?.name == "Alder Lane.gnucash" && app.link.fileName == nil)
        await app.link.acceptOffer()
        #expect(app.link.fileName == "Alder Lane.gnucash" && app.link.question == nil && app.link.problem == nil)
        return app
    }

    /// What a desktop does with the file: open, change and save.
    private func onDesktop(_ file: Data? = nil, _ change: (BookStore, Guid, Guid) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("desktop-\(phone.ids.guid())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("a.gnucash")
        let start: Data = if let file { file } else { await outside.file }
        try start.write(to: url)
        let store = try BookStore(url: url)
        let sale = try #require(try await store.transactions().first { $0.description == "Sale" })
        try await change(store, sale.splits[1].accountGuid, sale.splits[0].accountGuid)
        await store.close()
        await outside.set(try Data(contentsOf: url))
    }

    private func enter(_ app: AppModel, _ what: String, _ amount: String = "5") async throws {
        let session = try session(app)
        await session.overview.load()
        let sale = try await names(app, "Sale")
        let model = session.newEntry()
        (model.amount, model.what, model.kind) = (amount, what, .transfer)
        model.choose(sale.splits[0].accountGuid, for: .money)
        model.choose(sale.splits[1].accountGuid, for: .other)
        await model.save()
        #expect(model.isSaved)
    }

    private func names(_ app: AppModel, _ what: String) async throws -> SearchTransactions.Found {
        let found = try await session(app).tools.call(SearchTransactions(query: what)).transactions
        return try #require(found.first)
    }

    private func all(_ app: AppModel) async throws -> [String] {
        try await session(app).tools.call(SearchTransactions()).transactions.map(\.description).sorted()
    }

    private func inFile() async throws -> [String] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("look-\(phone.ids.guid())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("a.gnucash")
        try await outside.file.write(to: url)
        return try await BookStore(url: url).transactions().map(\.description).sorted()
    }

    @Test("what is entered here is in the file after leaving, compressed only if it was", arguments: [true, false])
    func gives(plain: Bool) async throws {
        let app = try await linked(plain: plain)
        await app.sceneChanged(to: .background)
        #expect(await outside.writes == 0)
        await app.sceneChanged(to: .active)
        try await enter(app, "Tea")
        await app.sceneChanged(to: .background)
        #expect(try await inFile() == ["Sale", "Tea"])
        #expect(await outside.writes == 1)
        #expect(await outside.file.starts(with: [0x1F, 0x8B]) != plain)
        await app.sceneChanged(to: .active)
        await app.link.run()
        #expect(await outside.writes == 1 && app.link.question == nil)
    }

    @Test("what a desktop changed is here at the next look, and the old book is kept as a version")
    func takes() async throws {
        let app = try await linked()
        try await onDesktop { store, bank, income in
            try await phone.post(store, "2027-01-06", "Rent", from: bank, to: income, 80_00)
        }
        await app.sceneChanged(to: .background)
        await app.sceneChanged(to: .active)
        #expect(try await all(app) == ["Rent", "Sale"])
        #expect(app.link.question == nil && app.link.problem == nil)
        // And this phone goes on from there.
        try await enter(app, "Tea")
        await app.link.run()
        #expect(try await inFile() == ["Rent", "Sale", "Tea"])
        let book = try phone.books.file(of: try #require(phone.books.open).id)
        #expect(!BookVersions(of: book).all.isEmpty)
    }

    @Test("both changed: nothing is written until someone chooses", arguments: [true, false])
    func conflict(keepsPhone: Bool) async throws {
        let app = try await linked()
        try await enter(app, "Tea")
        try await onDesktop { store, bank, income in
            try await phone.post(store, "2027-01-06", "Rent", from: bank, to: income, 80_00)
        }
        await app.link.run()
        #expect(app.link.question == .bothChanged)
        #expect(try await inFile() == ["Rent", "Sale"])
        #expect(try await all(app) == ["Sale", "Tea"])
        await app.link.run()
        #expect(app.link.question == .bothChanged)
        // Also after another launch.
        let again = await launch()
        await again.link.run()
        #expect(again.link.question == .bothChanged)

        if keepsPhone { await again.link.keepThisBook() } else { await again.link.keepTheFile() }
        #expect(again.link.question == nil && again.link.problem == nil)
        let right = keepsPhone ? ["Sale", "Tea"] : ["Rent", "Sale"]
        #expect(try await inFile() == right)
        #expect(try await all(again) == right)
        // The other one is a book of its own.
        let books = phone.books.all
        let other = try #require(books.first { $0.id != phone.books.open?.id })
        #expect(books.count == 2 && other.name == (keepsPhone ? "Alder Lane (from the file)" : "Alder Lane (from this iPhone)"))
        let kept = try await BookStore(url: phone.books.file(of: other.id)).transactions().map(\.description).sorted()
        #expect(kept == (keepsPhone ? ["Rent", "Sale"] : ["Sale", "Tea"]))
        await again.link.run()
        #expect(again.link.question == nil)
    }

    @Test("a desktop that had the book open all the time does not quietly take away what was entered here")
    func overwritten() async throws {
        let app = try await linked()
        let whileOpen = await outside.file
        try await enter(app, "Tea")
        await app.link.run()
        #expect(try await inFile() == ["Sale", "Tea"])
        // It knows nothing of the tea.
        try await onDesktop(whileOpen) { store, bank, income in
            try await phone.post(store, "2027-01-06", "Rent", from: bank, to: income, 80_00)
        }
        await app.link.run()
        #expect(app.link.question == .phoneWasOverwritten)
        #expect(try await all(app) == ["Sale", "Tea"])
        await app.link.keepTheFile()
        #expect(try await all(app) == ["Rent", "Sale"] && app.link.question == nil)
    }

    @Test("deleting on a desktop what was entered here is a change like any other, once it has been seen there")
    func deletedLater() async throws {
        let app = try await linked()
        try await enter(app, "Tea")
        await app.link.run()
        try await onDesktop { store, bank, income in
            try await phone.post(store, "2027-01-06", "Rent", from: bank, to: income, 80_00)
        }
        await app.link.run()
        #expect(try await all(app) == ["Rent", "Sale", "Tea"])
        try await onDesktop { store, _, _ in
            let tea = try #require(try await store.transactions().first { $0.description == "Tea" })
            try await store.deleteTransaction(tea.guid)
        }
        await app.link.run()
        #expect(app.link.question == nil)
        #expect(try await all(app) == ["Rent", "Sale"])
    }

    @Test("a desktop that is quicker by a moment wins the turn, and then it is asked")
    func race() async throws {
        let app = try await linked()
        try await enter(app, "Tea")
        let before = await outside.file
        try await onDesktop { store, bank, income in
            try await phone.post(store, "2027-01-06", "Rent", from: bank, to: income, 80_00)
        }
        let quicker = await outside.file
        await outside.set(before)
        await outside.beQuicker(with: quicker)
        await app.link.run()
        #expect(try await inFile() == ["Rent", "Sale"] && app.link.problem != nil)
        await app.link.run()
        #expect(app.link.question == .bothChanged)
    }

    @Test("a file that is gone, damaged or another format changes nothing here")
    func trouble() async throws {
        let app = try await linked()
        try await enter(app, "Tea")
        await outside.setGone(true)
        await app.link.run()
        #expect(app.link.problem?.contains("could not be reached") == true)
        await outside.setGone(false)
        let good = await outside.file
        await outside.set(good.prefix(good.count / 2))
        await app.link.run()
        #expect(app.link.problem?.contains("damaged") == true && app.link.question == nil)
        #expect(try await all(app) == ["Sale", "Tea"])
        await outside.set(good)
        await app.link.run()
        #expect(app.link.problem == nil)
        #expect(try await inFile() == ["Sale", "Tea"])
        app.link.stop()
        #expect(app.link.fileName == nil)
        await outside.set(Data("SQLite format 3\u{0}".utf8))
        await app.link.start(with: place)
        #expect(app.link.fileName == nil && app.link.problem?.contains("XML") == true)
    }

    @Test("linking with a file that says something else asks first")
    func different() async throws {
        let app = try await linked()
        app.link.stop()
        try await enter(app, "Tea")
        await app.link.start(with: place)
        #expect(app.link.question == .bothChanged)
        #expect(try await inFile() == ["Sale"])
        await app.link.keepThisBook()
        #expect(try await inFile() == ["Sale", "Tea"] && phone.books.all.count == 2)
    }
}
