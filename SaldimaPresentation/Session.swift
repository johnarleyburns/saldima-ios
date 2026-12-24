// SPDX-License-Identifier: AGPL-3.0-only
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
    public let account: AccountModel
    public let tools: any ToolCaller

    let tokens: TokenProvider
    let cache: SecureCache
    private let clock: any Clock
    private let when: WhenText
    private let ids: any IDGenerator
    private let onSignedOut: @MainActor () -> Void

    init(
        secret: Secret, fresh: TokenPair?, parts: AppParts,
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        let vault = parts.vault
        clock = parts.clock
        when = parts.when
        ids = parts.ids
        self.onSignedOut = onSignedOut
        tokens = TokenProvider(
            refreshToken: secret.refreshToken,
            fresh: fresh,
            oauth: OAuthClient(transport: parts.transport),
            clock: parts.clock,
            store: { try await vault.renew(Secret(refreshToken: $0, cacheKey: secret.cacheKey)) }
        )
        cache = SecureCache(
            files: parts.files, cryptography: parts.cryptography, clock: parts.clock, key: secret.cacheKey)
        tools = MCPClient(transport: parts.transport, tokens: tokens)
        overview = OverviewModel(
            tools: tools, cache: cache, clock: parts.clock, when: parts.when, onSignedOut: onSignedOut)
        books = BooksModel(tools: tools, overview: overview, onSignedOut: onSignedOut)
        review = ReviewModel(
            tools: tools, overview: overview, clock: parts.clock, when: parts.when, onSignedOut: onSignedOut)
        bank = BankModel(
            tools: tools, overview: overview, review: review, clock: parts.clock, when: parts.when,
            onSignedOut: onSignedOut)
        account = AccountModel(tools: tools, when: parts.when, onSignedOut: onSignedOut)
        receipts = ReceiptsModel(
            tools: tools, overview: overview, cache: cache, clock: parts.clock, ids: parts.ids, when: parts.when,
            onSignedOut: onSignedOut)
    }

    /// What to ask about, or nil until the book is known.
    public func asking(_ subject: (Guid, String) -> AskSubject, about id: Guid) -> AskSubject? {
        (overview.overview?.book.id).map { subject(id, $0) }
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
    let transport: any HTTPTransport
    let vault: any SecretVault
    let files: any CacheFiles
    let web: any WebSignIn
    let cryptography: any Cryptography
    let clock: any Clock
    let ids: any IDGenerator
    let when: WhenText

    public init(
        transport: any HTTPTransport, vault: any SecretVault, files: any CacheFiles,
        web: any WebSignIn, cryptography: any Cryptography, clock: any Clock,
        ids: any IDGenerator = SystemIDGenerator(), when: WhenText = WhenText()
    ) {
        self.transport = transport
        self.vault = vault
        self.files = files
        self.web = web
        self.cryptography = cryptography
        self.clock = clock
        self.ids = ids
        self.when = when
    }
}
