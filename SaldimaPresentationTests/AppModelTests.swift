// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// The whole app but its views, against a stand-in server.
@MainActor
@Suite("The app")
struct AppModelTests {
    private let server = FakeTokenServer()
    private let transport: FakeTransport
    private let keychain = FakeKeychain()
    private let files = FakeCacheFiles()
    private let web = FakeWebSignIn()
    private let clock = ManualClock(Date(timeIntervalSince1970: 1_800_000_000))

    init() throws {
        server.reply(.tool(try ContractFixtures.reply("get_overview")))
        let server = server
        transport = FakeTransport { try server.respond(to: $0) }
    }

    private func launch() async -> AppModel {
        let cryptography = FakeCryptography()
        let app = AppModel(
            parts: AppParts(
                transport: transport, vault: GuardedVault(keychain: keychain, cryptography: cryptography),
                files: files, web: web, cryptography: cryptography, clock: clock),
            sourceCommit: "abc123")
        await app.start()
        return app
    }

    private func signedIn() async throws -> (app: AppModel, session: Session) {
        let app = await launch()
        await app.signIn(.signIn)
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

    @Test("signs in, shows the book, and needs only Face ID the next time")
    func wholeWay() async throws {
        let first = await launch()
        #expect(isWelcome(first))
        await first.signIn(.signIn)
        let session = try #require(open(first))
        await session.overview.load()
        #expect(session.overview.bookName == "Alder Lane Insurance")
        #expect(server.snapshot.refreshes == 0)
        #expect(await keychain.prompts == 0)

        let second = await launch()
        #expect(await keychain.prompts == 1)
        let reopened = try #require(open(second))
        await reopened.overview.load()
        #expect(reopened.overview.trouble == nil)
        #expect(server.snapshot.refreshes == 1)
        #expect(web.pages.count == 1)

        // The renewed token was kept, so the launch after that works too.
        let third = try #require(open(await launch()))
        await third.overview.load()
        #expect(third.overview.trouble == nil)
    }

    @Test("creating an account opens the other page")
    func createAccount() async {
        let app = await launch()
        await app.signIn(.createAccount)
        #expect(web.pages.first?.absoluteString.contains("screen_hint=signup") == true)
        #expect(open(app) != nil)
    }

    @Test("a sign-in that does not finish leaves you where you were", arguments: [
        (SignInError.cancelled as any Error, AppModel.Notice?.none),
        (SignInError.refused, .signInFailed),
        (ClientError.unreachable, .offline),
    ])
    func unfinished(error: any Error, notice: AppModel.Notice?) async {
        web.person { _ in throw error }
        let app = await launch()
        await app.signIn(.signIn)
        #expect(isWelcome(app))
        #expect(app.notice == notice)
        #expect(!app.isSigningIn)
        #expect(await keychain.plainSlot == nil)
    }

    @Test("a wrong address from the browser signs nobody in")
    func hijacked() async {
        web.person { _ in URL(string: "https://saldima.com/ios/callback?code=evil&state=wrong")! }
        let app = await launch()
        await app.signIn(.signIn)
        #expect(app.notice == .signInFailed)
        #expect(transport.requests.isEmpty)
    }

    @Test("a phone without a passcode is told before anything else happens")
    func noPasscode() async {
        await keychain.setPasscode(false)
        let app = await launch()
        await app.signIn(.createAccount)
        #expect(app.notice == .needsPasscode)
        #expect(web.pages.isEmpty)
    }

    @Test("locking lets go of everything that was open")
    func locking() async throws {
        let app = await launch()
        await app.signIn(.signIn)
        weak let session = open(app)
        #expect(session != nil)
        await keychain.setPasscode(true)
        app.lock.lock()
        #expect(isLocked(app))
        #expect(session == nil)
    }

    @Test("coming back soon refreshes the balances; coming back late asks first")
    func comingBack() async throws {
        let (app, session) = try await signedIn()
        let calls = transport.requests.count
        await app.sceneChanged(to: .inactive)
        await app.sceneChanged(to: .active)
        #expect(transport.requests.count == calls)

        await app.sceneChanged(to: .background)
        try clock.advance(by: 60)
        await app.sceneChanged(to: .active)
        #expect(open(app) === session)
        #expect(transport.requests.count == calls + 1)

        await app.sceneChanged(to: .background)
        try clock.advance(by: 300)
        await app.sceneChanged(to: .active)
        #expect(await keychain.prompts == 1)
        #expect(open(app) != nil && open(app) !== session)
    }

    @Test("signing out leaves nothing behind")
    func signOut() async throws {
        let (app, _) = try await signedIn()
        #expect(await files.files.count == 1)
        await app.signOut()
        #expect(isWelcome(app))
        #expect(app.notice == nil)
        #expect(server.snapshot.isRevoked)
        #expect(await files.files.isEmpty)
        #expect(await keychain.plainSlot == nil)
        #expect(isWelcome(await launch()))
    }

    private let closing = HTTPResponse.tool(Data(
        #"{"purge_after":"2027-01-22T08:00:00.000Z","apple_subscription_active":true}"#.utf8))

    @Test("closing the account asks for Face ID, leaves nothing here, and says how to undo it")
    func deletes() async throws {
        let (app, _) = try await signedIn()
        server.reply(closing)
        #expect(await app.deleteAccount() == nil)
        #expect(await keychain.prompts == 1)
        #expect(isWelcome(app))
        #expect(await files.files.isEmpty)
        #expect(await keychain.plainSlot == nil)
        guard case .accountClosing(_, isBilledByApple: true) = app.notice else {
            Issue.record("said \(String(describing: app.notice))")
            return
        }
        #expect(app.notice?.text.contains("link in the email") == true)
        #expect(app.notice?.text.contains("Apple still bills you") == true)
    }

    @Test("without Face ID, nothing is asked of the server")
    func deletesOnlyForTheOwner() async throws {
        let (app, session) = try await signedIn()
        let before = transport.requests.count
        await keychain.setPasscode(false)
        #expect(await app.deleteAccount() != nil)
        #expect(transport.requests.count == before)
        #expect(open(app) === session)
    }

    @Test("an account that was not closed stays open, and says why")
    func deleteFails() async throws {
        let (app, session) = try await signedIn()
        server.reply(.json(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"Unknown tool: x"}}"#))
        #expect(await app.deleteAccount()?.contains("yet") == true)
        server.reply(.refusal("conflict", "This is a shared demo account."))
        #expect(await app.deleteAccount() == "This is a shared demo account.")
        transport.answer { _ in throw FakeTokenServer.Lost() }
        #expect(await app.deleteAccount()?.contains("may be locked already") == true)
        #expect(open(app) === session)
        #expect(!app.isDeleting)
    }

    @Test("signing out without a connection still does, and says what is left to do")
    func signOutOffline() async throws {
        let (app, _) = try await signedIn()
        transport.answer { _ in throw FakeTokenServer.Lost() }
        await app.signOut()
        #expect(isWelcome(app))
        #expect(app.notice == .serverNotTold)
        #expect(await files.files.isEmpty)
    }

    @Test("a sign-in ended on the server ends here, and says so")
    func endedElsewhere() async throws {
        let (app, session) = try await signedIn()
        server.revoke()
        await session.overview.refresh()
        // The app hears of it a moment later.
        for _ in 0..<1000 where !isWelcome(app) || app.notice == nil { await Task.yield() }
        #expect(isWelcome(app))
        #expect(app.notice == .signedOutByServer)
        #expect(await files.files.isEmpty)
        await app.signIn(.signIn)
        #expect(open(app) != nil)
        #expect(app.notice == nil)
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
