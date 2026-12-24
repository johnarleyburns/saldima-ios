// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaClient
import SaldimaCore

/// Everything that exists only while the book is open. Locking lets go of it.
@MainActor
public final class Session {
    public let overview: OverviewModel
    public let books: BooksModel
    public let tools: any ToolCaller

    let tokens: TokenProvider
    let cache: SecureCache

    init(
        secret: Secret, fresh: TokenPair?, parts: AppParts,
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        let vault = parts.vault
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
    let when: WhenText

    public init(
        transport: any HTTPTransport, vault: any SecretVault, files: any CacheFiles,
        web: any WebSignIn, cryptography: any Cryptography, clock: any Clock, when: WhenText = WhenText()
    ) {
        self.transport = transport
        self.vault = vault
        self.files = files
        self.web = web
        self.cryptography = cryptography
        self.clock = clock
        self.when = when
    }
}
