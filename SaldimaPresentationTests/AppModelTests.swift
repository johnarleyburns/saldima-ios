// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation
import Synchronization
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// The whole app but its views, with books in a folder of its own.
@MainActor
@Suite("The app")
struct AppModelTests {
    private let phone = Phone()
    private let keychain = FakeKeychain()
    private let files = FakeCacheFiles()

    private func launch() async -> AppModel {
        let cryptography = FakeCryptography()
        let app = AppModel(
            parts: AppParts(
                books: phone.books, transport: phone.bank.transport, bankKeys: phone.keys, vault: GuardedVault(keychain: keychain, cryptography: cryptography), files: files,
                cryptography: cryptography, clock: phone.clock, ids: phone.ids, when: phone.when),
            sourceCommit: "abc123")
        await app.start()
        return app
    }

    /// A GnuCash file as it would come out of the Files app.
    private func file() async throws -> Data {
        let other = Phone()
        let book = try await other.addBook()
        return try Data(contentsOf: other.books.file(of: book.id))
    }

    private func opened(_ name: String = "Alder Lane.gnucash") async throws -> (app: AppModel, session: Session) {
        let app = await launch()
        await app.open(try await file(), named: name)
        let session = try #require(open(app))
        await session.overview.load()
        return (app, session)
    }

    private func open(_ app: AppModel) -> Session? {
        if case .open(let session) = app.screen { session } else { nil }
    }

    private func isWelcome(_ app: AppModel) -> Bool {
        if case .welcome = app.screen { true } else { false }
    }

    private func isLocked(_ app: AppModel) -> Bool {
        if case .locked = app.screen { true } else { false }
    }

    @Test("opens a GnuCash file, shows it, and needs only Face ID the next time")
    func wholeWay() async throws {
        let first = await launch()
        #expect(isWelcome(first) && !first.hasBooks)
        await first.open(try await file(), named: "Alder Lane.gnucash")
        let session = try #require(open(first))
        await session.overview.load()
        #expect(session.overview.bookName == "Alder Lane")
        #expect(await keychain.prompts == 0)

        let second = await launch()
        #expect(await keychain.prompts == 1)
        let reopened = try #require(open(second))
        await reopened.overview.refresh()
        #expect(reopened.overview.bookName == "Alder Lane")
        #expect(reopened.overview.trouble == nil)
    }

    @Test("a file that is no book is turned away, and says so")
    func notABook() async {
        let app = await launch()
        await app.open(Data("hello".utf8), named: "x.gnucash")
        #expect(isWelcome(app))
        #expect(app.notice == .notABook)
        #expect(!app.isOpening && !app.hasBooks)
    }

    @Test("a new book has the template's accounts and nothing in them")
    func startNew() async throws {
        let app = await launch()
        await app.start(BookTemplates.insuranceAgency, named: " Alder Lane Insurance ", currency: "USD")
        let session = try #require(open(app))
        await session.overview.load()
        let overview = try #require(session.overview.overview)
        #expect(overview.book.name == "Alder Lane Insurance" && overview.book.currency == "USD")
        #expect(overview.accounts.count == BookTemplates.flatten(BookTemplates.insuranceAgency).count)
        #expect(overview.accounts.allSatisfy { $0.balance.rawValue == "0.00" })
    }

    @Test("the demo book balances, and has something this year and nothing after today")
    func demo() async throws {
        let app = await launch()
        await app.openDemo()
        let session = try #require(open(app))
        await session.overview.load()
        let overview = try #require(session.overview.overview)
        #expect(overview.book.name == "Demo book")
        #expect(overview.summary.imbalance.rawValue == "0.00")
        #expect(overview.summary.income.rawValue != "0.00" && overview.summary.expenses.rawValue != "0.00")
        let store = try BookStore(url: phone.books.file(of: overview.book.id))
        let transactions = try await store.transactions()
        #expect(transactions.count > 80)
        #expect(transactions.allSatisfy { $0.date >= "2026-07-01" && $0.date <= "2027-06-16" && $0.simplefinId == nil })
    }

    @Test("a phone without a passcode keeps no book")
    func noPasscode() async throws {
        await keychain.setPasscode(false)
        let app = await launch()
        await app.open(try await file(), named: "x.gnucash")
        #expect(app.notice == .needsPasscode)
        #expect(!app.hasBooks)
    }

    @Test("a second file opens beside the first; a bad one leaves the first open")
    func another() async throws {
        let (app, session) = try await opened()
        try phone.clock.advance(by: 60)
        await app.open(try await file(), named: "Harbor.gnucash")
        #expect(session.overview.bookName == "Harbor")
        #expect(session.books.books.map(\.name) == ["Alder Lane", "Harbor"])

        await app.open(Data("hello".utf8), named: "x.gnucash")
        #expect(session.overview.bookName == "Harbor")
        #expect(session.books.problem == AppModel.Notice.notABook.text)
    }

    @Test("a sign-in left from the online books is cleared away")
    func oldSignIn() async throws {
        let vault = GuardedVault(keychain: keychain, cryptography: FakeCryptography())
        try await vault.store(Secret(refreshToken: "old", cacheKey: Data(repeating: 1, count: 32)))
        let app = await launch()
        #expect(isWelcome(app))
        #expect(await keychain.plainSlot == nil)
        #expect(await keychain.prompts == 0)
    }

    @Test("books that came with a backup to a new phone open again, behind Face ID")
    func newPhone() async throws {
        try await phone.addBook()
        let app = await launch()
        #expect(isWelcome(app) && app.hasBooks)
        await app.openKeptBooks()
        #expect(open(app) != nil)
        #expect(await launch().hasBooks)
        #expect(await keychain.prompts == 1)
    }

    @Test("removing the last book leaves nothing behind")
    func remove() async throws {
        let (app, _) = try await opened()
        #expect(await app.removeOpenBook() == nil)
        #expect(await keychain.prompts == 1)
        #expect(isWelcome(app) && !app.hasBooks)
        #expect(await files.files.isEmpty)
        #expect(await keychain.plainSlot == nil)
    }

    @Test("removing a book forgets the key to its bank, and a copy holds the bank's list but no key")
    func removeWithBank() async throws {
        let (app, session) = try await opened()
        phone.bank.addAccount("chk", named: "Everyday Checking")
        let model = session.bank.connecting()
        await model.paste(FakeBank.token)
        #expect(model.step == .choosing)
        await model.link()
        #expect(model.step == .done)
        #expect(await phone.keys.addresses.count == 1)
        let copy = try #require(await session.copyToKeep())
        #expect(copy.data.range(of: Data("bank.json".utf8)) != nil)
        #expect(copy.data.range(of: Data("bridge.example.com".utf8)) == nil)
        #expect(await app.removeOpenBook() == nil)
        #expect(await phone.keys.addresses.isEmpty)
    }

    @Test("removing one of two opens the other")
    func removeOne() async throws {
        let (app, session) = try await opened()
        try phone.clock.advance(by: 60)
        await app.open(try await file(), named: "Harbor.gnucash")
        #expect(await app.removeOpenBook() == nil)
        #expect(open(app) === session)
        #expect(session.overview.bookName == "Alder Lane")
    }

    @Test("without Face ID, nothing is removed")
    func removeOnlyForTheOwner() async throws {
        let (app, session) = try await opened()
        await keychain.setPasscode(false)
        #expect(await app.removeOpenBook() != nil)
        #expect(app.hasBooks && open(app) === session)
    }

    @Test("a copy to keep has the book's name")
    func copy() async throws {
        let (_, session) = try await opened()
        let copy = try #require(await session.copyToKeep())
        #expect(copy.name == "Alder Lane")
        #expect(copy.data.starts(with: Data("PK".utf8)))
    }

    @Test("locking lets go of everything that was open")
    func locking() async throws {
        let app = await launch()
        await app.open(try await file(), named: "x.gnucash")
        weak let session = open(app)
        #expect(session != nil)
        app.lock.lock()
        #expect(isLocked(app))
        #expect(session == nil)
    }

    @Test("coming back late asks first")
    func comingBack() async throws {
        let (app, session) = try await opened()
        await app.sceneChanged(to: .background)
        try phone.clock.advance(by: 60)
        await app.sceneChanged(to: .active)
        #expect(open(app) === session)
        #expect(await keychain.prompts == 0)

        await app.sceneChanged(to: .background)
        try phone.clock.advance(by: 300)
        await app.sceneChanged(to: .active)
        #expect(await keychain.prompts == 1)
        #expect(open(app) != nil && open(app) !== session)
    }

    @Test("the content is covered whenever the app is not in front")
    func obscured() async {
        let app = await launch()
        let changes = Mutex(0)
        withObservationTracking {
            _ = app.isObscured
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        await app.sceneChanged(to: .inactive)
        #expect(app.isObscured)
        #expect(changes.withLock { $0 } == 1)
        await app.sceneChanged(to: .active)
        #expect(!app.isObscured)
    }

    @Test("links the source this build was made from")
    func source() async {
        #expect(await launch().sourceURL.absoluteString.hasSuffix("/saldima-ios/tree/abc123"))
    }
}
