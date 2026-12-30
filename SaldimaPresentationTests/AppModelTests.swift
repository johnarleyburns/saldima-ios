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
    private let folder = FakeBackupFolder()
    private let password = FakeBackupPassword()

    private func launch() async -> AppModel {
        let cryptography = FakeCryptography()
        let app = AppModel(
            parts: AppParts(
                books: phone.books, transport: phone.bank.transport, bankKeys: phone.keys,
                vault: GuardedVault(keychain: keychain, cryptography: cryptography), files: files, outsideFile: FakeOutsideFile(),
                backupFolder: folder, backupPassword: password,
                assistantSecret: FakeAssistantSecret(), quoteSecret: FakeAssistantSecret(), pause: {}, pages: FakePages(), cryptography: cryptography, clock: phone.clock,
                ids: phone.ids, when: phone.when, passwordWork: 1),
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

    @Test("a new book is asked once about its bank, and the card stays until Not now")
    func bankOffer() async throws {
        let (app, session) = try await opened()
        let book = try #require(session.overview.overview?.book.id)
        #expect(app.bankOffer.place(in: nil) == nil)
        #expect(app.bankOffer.place(in: session.overview.overview) == .sheet)
        app.bankOffer.seen(in: book)
        // Another launch, after a trip to the bank service.
        let again = await launch()
        #expect(again.bankOffer.place(in: session.overview.overview) == .card)
        again.bankOffer.notNow(in: book)
        again.bankOffer.seen(in: book)
        #expect(again.bankOffer.place(in: session.overview.overview) == nil)
        #expect(await launch().bankOffer.place(in: session.overview.overview) == nil)

        // The next book is asked again, the demo is not.
        await app.open(try await file(), named: "Second.gnucash")
        #expect(app.bankOffer.place(in: session.overview.overview) == .sheet)
        await app.openDemo()
        #expect(session.overview.bookName == "Demo book")
        #expect(app.bankOffer.place(in: session.overview.overview) == nil)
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

    // MARK: Backups

    private let place = URL(fileURLWithPath: "/Files/My backups", isDirectory: true)

    /// An app with one book that has a receipt and a linked bank.
    private func openedWithReceipt() async throws -> (app: AppModel, session: Session) {
        let (app, session) = try await opened()
        let accounts = try #require(session.overview.overview).accounts
        let expense = try #require(accounts.first { $0.type == "EXPENSE" && !$0.placeholder }).id
        let bank = try #require(accounts.first { $0.type == "BANK" && !$0.placeholder }).id
        _ = try await session.tools.call(CreateReceipt(
            idempotencyKey: phone.ids.guid().rawValue, image: ReceiptImage(Data("a photo".utf8), mimeType: .jpeg),
            date: Day("2027-06-01")!, description: "Paper", amount: Amount("12.50")!, expenseAccountId: expense,
            paymentAccountId: bank))
        return (app, session)
    }

    @Test("a backup is made at once, and opens again with its receipt after everything was lost", arguments: [nil, "correct horse"])
    func backupAndBack(secret: String?) async throws {
        let (app, _) = try await openedWithReceipt()
        #expect(app.backup.advice == .offer && app.backup.last == "Never")
        await app.backup.turnOn(in: place, password: secret)
        #expect(app.backup.problem == nil && app.backup.advice == nil)
        #expect(app.backup.folderName == "My backups" && app.backup.isLocked == (secret != nil))
        #expect(app.backup.last.hasPrefix("Today"))
        let (name, file) = try #require(await folder.files.first)
        #expect(name == "Alder Lane 2027-06-16.zip" + (secret == nil ? "" : ".age"))
        #expect((file.range(of: Data("a photo".utf8)) == nil) == (secret != nil))

        #expect(await app.removeOpenBook() == nil)
        #expect(isWelcome(app))
        await app.open(file, named: name)
        if let secret {
            #expect(app.lockedFile == name && isWelcome(app))
            await app.unlockFile(with: "wrong")
            #expect(app.isWrongPassword && app.lockedFile == name)
            await app.unlockFile(with: secret)
        }
        #expect(app.lockedFile == nil)
        let session = try #require(open(app))
        await session.overview.load()
        #expect(session.overview.bookName == "Alder Lane")
        let found = try await session.tools.call(SearchTransactions(query: "Paper", limit: 10)).transactions
        let receipt = try await session.tools.callWithImages(GetReceipt(transactionId: try #require(found.first?.guid)))
        #expect(receipt.images.first?.data == Data("a photo".utf8))
    }

    @Test("a locked file can be given up, and a damaged one is said to be that")
    func lockedFile() async throws {
        let locked = try Age(FakeCryptography()).lock(try await file(), password: "secret", work: 1)
        let app = await launch()
        await app.open(locked, named: "x.age")
        app.forgetLockedFile()
        #expect(app.lockedFile == nil && app.notice == nil)
        await app.open(locked.dropLast(3), named: "x.age")
        await app.unlockFile(with: "secret")
        #expect(app.lockedFile == nil && app.notice == .notABook && isWelcome(app))
    }

    @Test("leaving the app makes a backup only when something changed")
    func backupByItself() async throws {
        let (app, session) = try await openedWithReceipt()
        await app.sceneChanged(to: .background)
        #expect(await folder.writes == 0)
        await app.sceneChanged(to: .active)
        await app.backup.turnOn(in: place, password: nil)
        #expect(await folder.writes == 1)
        await app.sceneChanged(to: .background)
        #expect(await folder.writes == 1)

        let store = try BookStore(url: phone.books.file(of: try #require(phone.books.open?.id)))
        let accounts = try #require(session.overview.overview).accounts.filter { !$0.placeholder }
        try await phone.post(store, "2027-06-02", "Later", from: accounts[0].id, to: accounts[1].id, 1_00)
        await app.backup.run()
        #expect(await folder.writes == 2)
        // The same day, so the same file.
        #expect(await folder.files.count == 1)
        await app.backup.run(everything: true)
        #expect(await folder.writes == 3)
    }

    @Test("keeps the newest 14 days, and never touches another file")
    func backupsKept() async throws {
        let (app, _) = try await opened()
        await app.backup.turnOn(in: place, password: nil)
        for _ in 1...20 {
            try phone.clock.advance(by: 86_400)
            await app.backup.run(everything: true)
        }
        let names = await folder.files.keys.sorted()
        #expect(names.count == BackupModel.limit)
        #expect(names.last == "Alder Lane 2027-07-06.zip" && names.first == "Alder Lane 2027-06-23.zip")
    }

    @Test("two books of one name have a backup each")
    func backupTwins() async throws {
        let (app, _) = try await opened()
        try phone.clock.advance(by: 60)
        await app.open(try await file(), named: "Alder Lane.gnucash")
        await app.backup.turnOn(in: place, password: nil)
        #expect(await folder.files.keys.sorted() == ["Alder Lane 2 2027-06-16.zip", "Alder Lane 2027-06-16.zip"])
    }

    @Test("a folder that is gone is said, and so is a backup that got old")
    func backupTrouble() async throws {
        let (app, session) = try await openedWithReceipt()
        await app.backup.turnOn(in: place, password: nil)
        await folder.setGone(true)
        let store = try BookStore(url: phone.books.file(of: try #require(phone.books.open?.id)))
        let accounts = try #require(session.overview.overview).accounts.filter { !$0.placeholder }
        try await phone.post(store, "2027-06-02", "Later", from: accounts[0].id, to: accounts[1].id, 1_00)
        await app.backup.run()
        #expect(app.backup.problem?.contains("My backups") == true)
        #expect(app.backup.advice == nil)
        try phone.clock.advance(by: 8 * 86_400)
        #expect(app.backup.advice == .overdue(try #require(app.backup.problem)))

        // The plan outlives the app.
        let next = await launch()
        #expect(next.backup.folderName == "My backups")
        #expect(next.backup.advice == .overdue("The last backup is from Jun 16."))
        await folder.setGone(false)
        await next.backup.run()
        #expect(next.backup.advice == nil)
        await next.backup.turnOff()
        #expect(next.backup.folderName == nil && next.backup.advice == nil)
        #expect(await !folder.files.isEmpty)
    }

    @Test("not now means a week, and a password has to be long enough and the same twice")
    func backupAnswers() async throws {
        let (app, _) = try await opened()
        app.backup.notNow()
        #expect(app.backup.advice == nil)
        try phone.clock.advance(by: 8 * 86_400)
        #expect(app.backup.advice == .offer)
        #expect(BackupModel.problem(with: "short", again: "short") != nil)
        #expect(BackupModel.problem(with: "long enough", again: "long enougg") != nil)
        #expect(BackupModel.problem(with: "long enough", again: "long enough") == nil)
    }

    @Test("a copy cannot put a file anywhere but in its own folders")
    func hostileCopy() async throws {
        let book = try await file()
        let zip = ZipArchiveWriter().build([
            .init(name: "Copy/book.gnucash", data: book),
            .init(name: "Copy/receipts/../../../evil", data: Data([1])),
            .init(name: "Copy/receipts/..", data: Data([1])),
            .init(name: "Copy/statements/june.pdf", data: Data([2])),
            .init(name: "Copy/other.txt", data: Data([3])),
            .init(name: "/etc/evil", data: Data([4])),
        ])
        let app = await launch()
        await app.open(zip, named: "Mine.zip")
        let id = try #require(phone.books.open?.id)
        let folder = try phone.books.file(of: id).deletingLastPathComponent()
        let all = try #require(FileManager.default.enumerator(atPath: phone.root.path)?.allObjects as? [String])
        #expect(!all.contains { $0.contains("evil") || $0.contains("other") })
        #expect(try Data(contentsOf: folder.appendingPathComponent("statements/june.pdf")) == Data([2]))
        #expect(phone.books.open?.name == "Mine")
    }
}
