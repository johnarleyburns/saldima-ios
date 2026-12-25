// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Everything that exists only while the book is open. Locking lets go of it.
@MainActor
public final class Session {
    public let overview: OverviewModel
    public let books: BooksModel
    public let review: ReviewModel
    public let bank: BankModel
    public let receipts: ReceiptsModel
    public let tools: any ToolCaller

    let cache: SecureCache
    private let phone: PhoneBooks
    private let clock: any Clock
    private let when: WhenText
    private let ids: any IDGenerator
    /// The book is on the phone, so no server can end this.
    private let onSignedOut: @MainActor () -> Void = {}

    init(secret: Secret, parts: AppParts) {
        clock = parts.clock
        when = parts.when
        ids = parts.ids
        phone = parts.books
        cache = SecureCache(
            files: parts.files, cryptography: parts.cryptography, clock: parts.clock, key: secret.cacheKey)
        tools = LocalBook(
            books: parts.books, transport: parts.transport, keys: parts.bankKeys, clock: parts.clock, ids: parts.ids,
            when: parts.when)
        overview = OverviewModel(
            tools: tools, cache: cache, clock: parts.clock, when: parts.when, onSignedOut: onSignedOut)
        books = BooksModel(tools: tools, overview: overview, onSignedOut: onSignedOut)
        review = ReviewModel(
            tools: tools, overview: overview, clock: parts.clock, when: parts.when, onSignedOut: onSignedOut)
        bank = BankModel(
            tools: tools, overview: overview, review: review, clock: parts.clock, when: parts.when,
            onSignedOut: onSignedOut)
        receipts = ReceiptsModel(
            tools: tools, overview: overview, cache: cache, clock: parts.clock, ids: parts.ids, when: parts.when,
            onSignedOut: onSignedOut)
    }

    /// Another book was opened, added or removed.
    func showOpenBook() async {
        await overview.startOver()
        await books.load()
    }

    /// The open book and its receipts as one file, or nil if it cannot be read.
    public func copyToKeep() async -> (name: String, data: Data)? {
        guard let book = phone.open else { return nil }
        let (phone, clock) = (phone, clock)
        let data = await Task.detached { try? phone.archive(book.id, clock: clock) }.value
        return data.map { (book.name, $0) }
    }

    public func activity(of account: Overview.Account) -> ActivityModel {
        ActivityModel(
            account: account, tools: tools, cache: cache, clock: clock, when: when, onSignedOut: onSignedOut)
    }

    public func transaction(_ header: TransactionHeader) -> TransactionModel {
        TransactionModel(header, tools: tools, clock: clock, ids: ids, when: when, onSignedOut: onSignedOut)
    }
}

/// What the app target has to supply.
public struct AppParts: Sendable {
    let books: PhoneBooks
    let transport: any HTTPTransport
    let bankKeys: any BankKeys
    let vault: any SecretVault
    let files: any CacheFiles
    let cryptography: any Cryptography
    let clock: any Clock
    let ids: any IDGenerator
    let when: WhenText

    public init(
        books: PhoneBooks, transport: any HTTPTransport, bankKeys: any BankKeys, vault: any SecretVault, files: any CacheFiles, cryptography: any Cryptography, clock: any Clock,
        ids: any IDGenerator = SystemIDGenerator(), when: WhenText = WhenText()
    ) {
        self.books = books
        self.transport = transport
        self.bankKeys = bankKeys
        self.vault = vault
        self.files = files
        self.cryptography = cryptography
        self.clock = clock
        self.ids = ids
        self.when = when
    }
}
