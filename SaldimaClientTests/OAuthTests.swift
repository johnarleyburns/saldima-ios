// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaTestKit

private func fields(_ text: String) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (URLComponents(string: "x:?\(text)")?.queryItems ?? []).map {
        ($0.name, $0.value ?? "")
    })
}

/// The example in RFC 7636, appendix B.
private let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
private let rfcChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"

/// Gives the RFC's bytes for the first request, so its answer can be checked.
private struct RFCCryptography: Cryptography {
    func decode(_ text: String) -> Data {
        let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: base64 + "=")!
    }

    func sha256(_ data: Data) -> Data {
        data == Data(rfcVerifier.utf8) ? decode(rfcChallenge) : Data()
    }

    func seal(_ data: Data, key _: Data, binding _: Data) -> Data { data }
    func open(_ sealed: Data, key _: Data, binding _: Data) -> Data { sealed }

    func randomBytes(_ count: Int) -> Data {
        count == 32 ? decode(rfcVerifier) : Data(repeating: 0xFF, count: count)
    }
}

@Suite("Signing in")
struct SignInTests {
    let attempt = SignInAttempt(.signIn, cryptography: RFCCryptography())

    private func returned(_ query: String, base: String = "https://saldima.com/ios/callback") -> URL {
        URL(string: "\(base)?\(query)")!
    }

    @Test("opens the server's page with everything it requires")
    func page() throws {
        let url = attempt.url
        #expect(url.absoluteString.hasPrefix("https://mcp.saldima.com/oauth/authorize?"))
        #expect(fields(try #require(url.query(percentEncoded: true))) == [
            "response_type": "code",
            "client_id": "saldima-ios",
            "redirect_uri": "https://saldima.com/ios/callback",
            "state": "_____________________w",
            "code_challenge": rfcChallenge,
            "code_challenge_method": "S256",
        ])
        #expect(!url.absoluteString.contains(rfcVerifier))
    }

    @Test("creating an account opens the same flow on another page")
    func signUp() throws {
        let url = SignInAttempt(.createAccount, cryptography: RFCCryptography()).url
        #expect(fields(try #require(url.query(percentEncoded: true)))["screen_hint"] == "signup")
    }

    @Test("no two attempts are alike")
    func unique() {
        let cryptography = FakeCryptography()
        #expect(
            SignInAttempt(.signIn, cryptography: cryptography)
                != SignInAttempt(.signIn, cryptography: cryptography))
    }

    @Test("reads the code it was sent back")
    func code() throws {
        #expect(try attempt.code(from: returned("code=abc%2B1&state=_____________________w")) == "abc+1")
    }

    @Test("believes nothing without the right state, address and shape", arguments: [
        "https://saldima.com/ios/callback?code=abc",
        "https://saldima.com/ios/callback?code=abc&state=wrong",
        "https://saldima.com/ios/callback?error=access_denied&state=wrong",
        "https://saldima.com/ios/callback?code=abc&state=_____________________w&state=_____________________w",
        "https://saldima.com/ios/callback?state=_____________________w",
        "https://saldima.com/ios/callback?code=&state=_____________________w",
        "https://saldima.com/ios/other?code=abc&state=_____________________w",
        "https://evil.example/ios/callback?code=abc&state=_____________________w",
        "http://saldima.com/ios/callback?code=abc&state=_____________________w",
    ])
    func refuses(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(throws: SignInError.unexpectedReturn) { try attempt.code(from: url) }
    }

    @Test("changing your mind is not an error to explain")
    func cancelled() {
        #expect(throws: SignInError.cancelled) {
            try attempt.code(from: returned("error=access_denied&state=_____________________w"))
        }
        #expect(throws: SignInError.refused) {
            try attempt.code(from: returned("error=server_error&state=_____________________w"))
        }
    }

    @Test("trades the code for tokens, proving it was this app that asked")
    func exchange() async throws {
        let transport = FakeTransport { _ in
            .json(#"{"access_token":"a","refresh_token":"r","expires_in":3600}"#)
        }
        let pair = try await OAuthClient(transport: transport).exchange(code: "a+b&c=d", for: attempt)
        #expect(pair == TokenPair(accessToken: "a", refreshToken: "r", expiresIn: 3600))
        let request = try #require(transport.requests.first)
        #expect(request.url.absoluteString == "https://mcp.saldima.com/oauth/token")
        #expect(fields(String(decoding: request.body, as: UTF8.self)) == [
            "grant_type": "authorization_code",
            "code": "a+b&c=d",
            "redirect_uri": "https://saldima.com/ios/callback",
            "client_id": "saldima-ios",
            "code_verifier": rfcVerifier,
        ])
    }
}

@Suite("Staying signed in")
struct TokenProviderTests {
    /// What is in the Keychain.
    private actor Vault {
        private(set) var token = "refresh-0"
        var isBroken = false
        struct Broken: Error {}
        func save(_ new: String) throws {
            if isBroken { throw Broken() }
            token = new
        }
        func setBroken(_ broken: Bool) { isBroken = broken }
    }

    private let server = FakeTokenServer()
    private let clock = ManualClock()
    private let vault = Vault()
    private let transport: FakeTransport

    init() {
        let server = server
        transport = FakeTransport { try server.respond(to: $0) }
    }

    /// The app as it is after an unlock: all it knows is what the vault holds.
    private func launch() async -> TokenProvider {
        TokenProvider(
            refreshToken: await vault.token, oauth: OAuthClient(transport: transport),
            clock: clock, store: { [vault] in try await vault.save($0) })
    }

    /// Whether the server accepts a token, which also counts as using it.
    private func works(_ token: String) async throws -> Bool {
        let request = HTTPRequest(
            post: SaldimaServer.mcp, headers: ["Authorization": "Bearer \(token)"], body: Data())
        return try await transport.send(request).status == 200
    }

    @Test("refreshes once, keeps the new token safe, and uses it until it is nearly over")
    func refreshes() async throws {
        let tokens = await launch()
        let first = try await tokens.current()
        #expect(try await works(first))
        #expect(await vault.token == "refresh-1")
        try clock.advance(by: 3600 - 61)
        #expect(try await tokens.current() == first)
        try clock.advance(by: 2)
        #expect(try await tokens.current() != first)
        #expect(server.snapshot.refreshes == 2)
    }

    @Test("a sign-in's own tokens are used as they are")
    func fresh() async throws {
        let tokens = TokenProvider(
            refreshToken: "refresh-0",
            fresh: TokenPair(accessToken: "new", refreshToken: "refresh-0", expiresIn: 3600),
            oauth: OAuthClient(transport: transport), clock: clock, store: { _ in })
        #expect(try await tokens.current() == "new")
        #expect(server.snapshot.refreshes == 0)
    }

    @Test("ten calls refused together cause one refresh")
    func together() async throws {
        let tokens = await launch()
        let old = try await tokens.current()
        #expect(try await works(old))
        server.expireAccess()
        let new = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<10 { group.addTask { try await tokens.replacing(old) } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(new == ["access-2"])
        #expect(server.snapshot.refreshes == 2)
    }

    @Test("ten calls at launch cause one refresh")
    func atLaunch() async throws {
        let tokens = await launch()
        try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<10 { group.addTask { try await tokens.current() } }
            for try await token in group { #expect(token == "access-1") }
        }
        #expect(server.snapshot.refreshes == 1)
    }

    @Test("a refresh whose reply was lost works the next time, even after a restart")
    func lostReply() async throws {
        let tokens = await launch()
        server.cause(.replyLost)
        await #expect(throws: ClientError.unreachable) { try await tokens.current() }
        #expect(try await works(tokens.current()))

        try clock.advance(by: 3600)
        server.cause(.replyLost)
        await #expect(throws: ClientError.unreachable) { try await tokens.current() }
        #expect(try await works(await launch().current()))
    }

    @Test("a bad moment never ends the sign-in", arguments: [
        (FakeTokenServer.Trouble.neverArrived, ClientError.unreachable),
        (.status(500), .unavailable(status: 500)),
        (.status(503), .unavailable(status: 503)),
        (.status(429), .unavailable(status: 429)),
        (.status(400), .unavailable(status: 400)),
        (.status(401), .unavailable(status: 401)),
    ])
    func badMoment(trouble: FakeTokenServer.Trouble, expected: ClientError) async throws {
        let tokens = await launch()
        server.cause(trouble)
        await #expect(throws: expected) { try await tokens.current() }
        #expect(await vault.token == "refresh-0")
        #expect(try await works(tokens.current()))
    }

    @Test("only the server's own word ends it, and then it is not asked again")
    func ended() async throws {
        let tokens = await launch()
        server.revoke()
        await #expect(throws: ClientError.signedOut) { try await tokens.current() }
        await #expect(throws: ClientError.signedOut) { try await tokens.current() }
        #expect(server.snapshot.refreshes == 1)
    }

    @Test("a token that could not be stored is not used, so nothing is lost")
    func cannotStore() async throws {
        let tokens = await launch()
        await vault.setBroken(true)
        await #expect(throws: ClientError.cannotStore) { try await tokens.current() }
        await vault.setBroken(false)
        #expect(await vault.token == "refresh-0")
        #expect(try await works(await launch().current()))
    }

    @Test("a screen that goes away does not cancel the refresh for others")
    func cancelledCaller() async throws {
        let tokens = await launch()
        let leaving = Task { try await tokens.current() }
        leaving.cancel()
        #expect(try await tokens.current() == "access-1")
        #expect(server.snapshot.refreshes == 1)
    }

    @Test("signing out tells the server, and nothing works afterwards")
    func signOut() async throws {
        let tokens = await launch()
        _ = try await tokens.current()
        try await tokens.signOut()
        #expect(server.snapshot.isRevoked)
        await #expect(throws: ClientError.signedOut) { try await tokens.current() }
        await #expect(throws: ClientError.signedOut) { try await tokens.replacing("access-1") }
        let sent = try #require(transport.requests.last)
        #expect(sent.url.path == "/oauth/revoke")
        #expect(String(decoding: sent.body, as: UTF8.self) == "token=refresh-1&client_id=saldima-ios")
    }

    @Test("signing out without a connection still ends it here, and says so")
    func signOutOffline() async throws {
        let tokens = await launch()
        _ = try await tokens.current()
        transport.answer { _ in throw FakeTokenServer.Lost() }
        await #expect(throws: ClientError.unreachable) { try await tokens.signOut() }
        await #expect(throws: ClientError.signedOut) { try await tokens.current() }
    }
}
