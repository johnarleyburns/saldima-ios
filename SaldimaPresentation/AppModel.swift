// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaCore

/// What the whole app is showing. The view reads it and decides nothing.
@MainActor
@Observable
public final class AppModel {
    public enum Screen {
        case blank
        case welcome
        case locked(LockController.Trouble?)
        case unlocking
        case open(Session)
    }

    /// Something to tell the person on the welcome screen.
    public enum Notice: Equatable, Sendable {
        case needsPasscode
        case notABook
        case failed

        public var text: String {
            switch self {
            case .needsPasscode:
                say("Set a passcode on this iPhone first. It is what encrypts your book.")
            case .notABook:
                say("That is not a GnuCash book or a Saldima backup, or the file is damaged. Nothing was added.")
            case .failed:
                say("That did not work. Is there enough space on this iPhone?")
            }
        }
    }

    public let lock: LockController
    public private(set) var isObscured = false
    /// A file is being read in.
    public private(set) var isOpening = false
    public private(set) var notice: Notice?

    /// The public source of this exact build, as the licence requires.
    public let sourceURL: URL

    public let backup: BackupModel
    public let link: FileLinkModel
    public let bankOffer: BankOfferModel
    public let assistant: AssistantModel
    public let tips: TipModel
    /// The name of a file that is locked with a password, while it waits for that.
    public private(set) var lockedFile: String?
    /// The last password was not the right one.
    public private(set) var isWrongPassword = false

    private let parts: AppParts
    @ObservationIgnored private var lockedContents = Data()
    private var session: Session?
    @ObservationIgnored private var wasAway = false

    public init(parts: AppParts, sourceCommit: String, lockDelay: LockDelay = .standard) {
        self.parts = parts
        backup = BackupModel(parts: parts)
        link = FileLinkModel(parts: parts)
        bankOffer = BankOfferModel(books: parts.books)
        assistant = AssistantModel(transport: parts.transport, secret: parts.assistantSecret, apple: parts.apple)
        tips = TipModel(parts.tips)
        sourceURL = SourceOffer.url(commit: sourceCommit)
        lock = LockController(vault: parts.vault, clock: parts.clock, delay: lockDelay)
        link.takeIn = { [weak self] file in
            if let session = self?.session { return try await session.takeIn(file) }
            guard let id = parts.books.open?.id else { return }
            try parts.books.replace(id, with: file)
        }
        lock.onChange = { [weak self] in self?.lockChanged(to: $0) }
    }

    public var screen: Screen {
        switch lock.state {
        case .starting: .blank
        case .noBook: .welcome
        case .locked(let trouble): .locked(trouble)
        case .unlocking: .unlocking
        case .unlocked: session.map(Screen.open) ?? .blank
        }
    }

    public func start() async {
        // A sign-in from when books were kept online opens nothing any more.
        if !hasBooks, await parts.vault.isFilled() {
            try? await parts.files.eraseAll()
            try? await parts.vault.erase()
        }
        await lock.start()
    }

    /// Books can be here with nothing guarding them: on a new iPhone set up from
    /// a backup, or after its passcode was taken off.
    public var hasBooks: Bool { parts.books.open != nil }

    /// Covers the content whenever the app is not in front, so the app switcher
    /// never shows it.
    ///
    /// Returns when the backup is made too, so the phone has to be asked for time.
    public func sceneChanged(to scene: LockController.Scene) async {
        isObscured = scene != .active
        if scene == .background { wasAway = true }
        let before = session
        await lock.sceneChanged(to: scene)
        if scene == .background, before != nil {
            await link.run()
            await backup.run()
        }
        guard scene == .active, wasAway else { return }
        wasAway = false
        // A session that was just opened loads by itself.
        if let session, session === before {
            await link.run()
            if link.question == nil { await session.plans.enterAutomatic() }
            await session.overview.refresh()
        }
    }

    /// Takes in a GnuCash file, or a backup of ours, and opens it.
    /// `place` is where the file lies, if changes can be saved back there.
    public func open(_ file: Data, named name: String, from place: URL? = nil) async {
        if Age.isLocked(file) {
            (lockedFile, lockedContents, isWrongPassword) = (name, file, false)
        } else {
            let isIn = await take(named: name) { file }
            if isIn, let place { link.offer(place, holding: file) }
        }
    }

    /// Opens the backup that waits for its password.
    public func unlockFile(with password: String) async {
        guard let name = lockedFile, !isOpening else { return }
        let (file, cryptography) = (lockedContents, parts.cryptography)
        isOpening = true
        isWrongPassword = false
        let opened: Result<Data, Age.Failure> = await Task.detached {
            do {
                return .success(try Age(cryptography).unlock(file, password: password))
            } catch {
                return .failure(error as? Age.Failure ?? .damaged)
            }
        }.value
        isOpening = false
        // Given up in the meantime.
        guard lockedFile == name else { return }
        switch opened {
        case .success(let file):
            forgetLockedFile()
            await take(named: name) { file }
        case .failure(.wrongPassword):
            isWrongPassword = true
        case .failure:
            forgetLockedFile()
            tell(.notABook)
        }
    }

    public func forgetLockedFile() {
        (lockedFile, lockedContents, isWrongPassword) = (nil, Data(), false)
    }

    /// Starts a new book and opens it. `currency` is a code such as "USD".
    public func start(_ template: BookTemplate, named name: String, currency: String) async {
        await take(named: name) { [parts] in try parts.books.make(from: template, currency: currency, ids: parts.ids) }
    }

    /// Opens a made-up book to look around in.
    public func openDemo() async {
        let today = parts.when.dayOf(parts.clock.now()).rawValue
        await take(named: say("Demo book"), isDemo: true) { [parts] in
            try await parts.books.makeDemo(today: today, ids: parts.ids)
        }
    }

    @discardableResult
    private func take(named name: String, isDemo: Bool = false, _ file: () async throws -> Data) async -> Bool {
        guard !isOpening else { return false }
        isOpening = true
        notice = nil
        defer { isOpening = false }
        guard await parts.vault.canStore() else { return fail(.needsPasscode) }
        do {
            let book = try await parts.books.add(await file(), named: name, clock: parts.clock, ids: parts.ids)
            // Nobody has a bank for a made-up book.
            if isDemo {
                bankOffer.notNow(in: book.id)
                QuotesModel.notNow(in: book.id, of: parts.books)
            }
        } catch PhoneBooks.Failure.notABook {
            return fail(.notABook)
        } catch {
            return fail(.failed)
        }
        if let session {
            await session.showOpenBook()
            await session.plans.enterAutomatic()
        } else {
            await guardBooks()
        }
        return session != nil
    }

    /// Puts books that are here already behind Face ID, and opens them.
    public func openKeptBooks() async {
        guard !isOpening, hasBooks, lock.state == .noBook else { return }
        isOpening = true
        notice = nil
        defer { isOpening = false }
        guard await parts.vault.canStore() else { return tell(.needsPasscode) }
        await guardBooks()
    }

    /// Deletes the open book from this phone, after Face ID. Returns why it did
    /// not, or nil when it did or when the person thought better of it.
    public func removeOpenBook() async -> String? {
        guard let session, let book = parts.books.open else { return nil }
        do {
            // The phone may be in someone else's hands.
            _ = try await parts.vault.open()
        } catch VaultError.cancelled {
            return nil
        } catch {
            return say("That was not recognised, so nothing was removed.")
        }
        guard session === self.session, parts.books.open?.id == book.id else { return nil }
        let connections = (try? BankRecord.load(from: parts.books, book.id))?.connections ?? []
        do {
            try parts.books.remove(book.id)
            for connection in connections { try? await parts.bankKeys.forget(connection.id) }
        } catch {
            return say("The book could not be removed. Please try again.")
        }
        try? await parts.files.eraseAll()
        if hasBooks {
            await session.showOpenBook()
        } else {
            try? await lock.signOut()
        }
        return nil
    }

    private func guardBooks() async {
        do {
            try await lock.begin(Secret(refreshToken: "", cacheKey: parts.cryptography.randomBytes(32)))
        } catch VaultError.noPasscode {
            tell(.needsPasscode)
        } catch {
            tell(.failed)
        }
    }

    private func fail(_ notice: Notice) -> Bool {
        tell(notice)
        return false
    }

    /// On the welcome screen, or over the book that is open.
    private func tell(_ notice: Notice) {
        if let session { session.books.problem = notice.text } else { self.notice = notice }
    }

    private func lockChanged(to state: LockController.State) {
        guard case .unlocked(let secret) = state else {
            assistant.close()
            session?.talk.giveUp()
            return session = nil
        }
        let session = Session(secret: secret, parts: parts)
        self.session = session
        notice = nil
        Task {
            await assistant.open()
            await link.run()
            // Never into a book that may be the older of two. A session that was locked meanwhile is let go.
            if link.question == nil, let plans = self.session?.plans { await plans.enterAutomatic() }
            await backup.run()
        }
    }
}
