// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// A folder of its own for each test, with one book in it.
private struct Shelf {
    let folder: URL
    let book: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("versions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        book = folder.appendingPathComponent("book.gnucash")
        let sample = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Fixtures/books/oracle-mini.gnucash")
        try FileManager.default.copyItem(at: sample, to: book)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    /// Opens the book and adds one account, the way a day's work would.
    func addAccount(_ name: String) async throws {
        let store = try BookStore(url: book)
        try await add(name, to: store)
        await store.close()
    }

    func add(_ name: String, to store: BookStore) async throws {
        let parent = try #require(try await store.accounts().first)
        let type = try #require(AccountType(rawValue: parent.accountType))
        try await store.createAccount(
            AccountDraft(name: name, type: type, parentGuid: parent.guid), ids: SystemIDGenerator())
    }

    func names(in url: URL) async throws -> Set<String> {
        func flat(_ accounts: [Account]) -> [String] { accounts.flatMap { [$0.name] + flat($0.children) } }
        let store = try BookStore(url: url)
        return Set(flat(try await store.accounts()))
    }
}

@Suite("Saving a book")
struct BookVersionsTests {
    @Test("the book as it was before today's changes is kept")
    func keepsThePrevious() async throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let before = try Data(contentsOf: shelf.book)

        try await shelf.addAccount("First")

        let kept = BookVersions(of: shelf.book).all
        #expect(kept.count == 1)
        #expect(try kept.first.map { try Data(contentsOf: $0) } == before)
        #expect(try await shelf.names(in: shelf.book).contains("First"))
    }

    @Test("many changes in one sitting keep one version, not one each")
    func onePerSitting() async throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let store = try BookStore(url: shelf.book)

        for name in ["First", "Second", "Third"] { try await shelf.add(name, to: store) }

        #expect(BookVersions(of: shelf.book).all.count == 1)
    }

    @Test("only the newest twenty are kept, newest first")
    func keepsTwenty() async throws {
        let shelf = try Shelf()
        defer { shelf.remove() }

        for number in 1...22 { try await shelf.addAccount("Account \(number)") }

        let kept = BookVersions(of: shelf.book).all
        #expect(kept.count == BookVersions.limit)
        let newest = try await shelf.names(in: try #require(kept.first))
        #expect(newest.contains("Account 21") && !newest.contains("Account 22"))
        let oldest = try await shelf.names(in: try #require(kept.last))
        #expect(oldest.contains("Account 2") && !oldest.contains("Account 3"))
    }

    @Test("going back to a version keeps what it replaced")
    func restores() async throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        try await shelf.addAccount("Mistake")
        let versions = BookVersions(of: shelf.book)

        try versions.restore(try #require(versions.all.first))

        #expect(try await !shelf.names(in: shelf.book).contains("Mistake"))
        #expect(try await shelf.names(in: try #require(versions.all.first)).contains("Mistake"))
    }

    @Test("a save that fails leaves the old book whole and nothing half-written")
    func failedSave() async throws {
        let shelf = try Shelf()
        defer { shelf.remove() }
        let before = try Data(contentsOf: shelf.book)
        // A folder in the way is a save that cannot work.
        let blocked = shelf.folder.appendingPathComponent("blocked", isDirectory: true)
        try FileManager.default.createDirectory(
            at: blocked.appendingPathComponent("inside"), withIntermediateDirectories: true)

        #expect(throws: (any Error).self) { try BookVersions(of: blocked).save(Data("new".utf8), keepingOld: false) }

        #expect(try Data(contentsOf: shelf.book) == before)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: shelf.folder.path))
            == ["blocked", "book.gnucash"])
    }
}
