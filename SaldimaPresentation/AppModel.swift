// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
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
        case signedOutByServer
        /// Signed out here, but the server could not be told.
        case serverNotTold
        case offline
        case needsPasscode
        case signInFailed
        case accountClosing(until: String, isBilledByApple: Bool)

        public var text: String {
            switch self {
            case .signedOutByServer:
                "You were signed out. Sign in again to see your book."
            case .serverNotTold:
                "You are signed out on this iPhone, but Saldima could not be told. To be sure, remove it on saldima.com under Settings, MCP connections."
            case .offline:
                "No connection. Try again when you are online."
            case .needsPasscode:
                "Set a passcode on this iPhone first. Saldima keeps your sign-in behind it."
            case .signInFailed:
                "That did not work. Please try again."
            case .accountClosing(let day, let isBilledByApple):
                "Your account is locked. Everything in it is deleted for good on \(day). To undo that, use the link in the email we sent you."
                    + (isBilledByApple ? " Apple still bills you until you cancel the subscription in Settings, Apple Account." : "")
            }
        }
    }

    public let lock: LockController
    public private(set) var isObscured = false
    public private(set) var isSigningIn = false
    public private(set) var isDeleting = false
    public private(set) var notice: Notice?

    /// The public source of this exact build, as the licence requires.
    public let sourceURL: URL

    private let parts: AppParts
    private var session: Session?
    /// The tokens a sign-in just brought, for the session about to open.
    @ObservationIgnored private var fresh: TokenPair?
    @ObservationIgnored private var wasAway = false

    public init(parts: AppParts, sourceCommit: String, lockDelay: LockDelay = .standard) {
        self.parts = parts
        sourceURL = SourceOffer.url(commit: sourceCommit)
        lock = LockController(vault: parts.vault, clock: parts.clock, delay: lockDelay)
        lock.onChange = { [weak self] in self?.lockChanged(to: $0) }
    }

    public var screen: Screen {
        switch lock.state {
        case .starting: .blank
        case .signedOut: .welcome
        case .locked(let trouble): .locked(trouble)
        case .unlocking: .unlocking
        case .unlocked: session.map(Screen.open) ?? .blank
        }
    }

    public func start() async { await lock.start() }

    /// Covers the content whenever the app is not in front, so the app switcher
    /// never shows it.
    public func sceneChanged(to scene: LockController.Scene) async {
        isObscured = scene != .active
        if scene == .background { wasAway = true }
        let before = session
        await lock.sceneChanged(to: scene)
        guard scene == .active, wasAway else { return }
        wasAway = false
        // A session that was just opened loads by itself.
        if let session, session === before { await session.overview.refresh() }
    }

    public func signIn(_ start: SignInAttempt.Start) async {
        guard !isSigningIn, lock.state == .signedOut else { return }
        isSigningIn = true
        notice = nil
        defer { isSigningIn = false }
        // Asked first: finding out after creating an account would be cruel.
        guard await parts.vault.canStore() else { return notice = .needsPasscode }
        do {
            let attempt = SignInAttempt(start, cryptography: parts.cryptography)
            let returned = try await parts.web.open(attempt.url, returningTo: SignInAttempt.callback)
            let pair = try await OAuthClient(transport: parts.transport)
                .exchange(code: attempt.code(from: returned), for: attempt)
            fresh = pair
            defer { fresh = nil }
            try await lock.signedIn(Secret(
                refreshToken: pair.refreshToken, cacheKey: parts.cryptography.randomBytes(32)))
        } catch SignInError.cancelled {
            // Their choice. Nothing to say.
        } catch ClientError.unreachable {
            notice = .offline
        } catch VaultError.noPasscode {
            notice = .needsPasscode
        } catch {
            notice = .signInFailed
        }
    }

    public func signOut() async {
        guard let session else { return }
        do {
            try await session.tokens.signOut()
            await forget(session)
        } catch {
            await forget(session)
            notice = .serverNotTold
        }
    }

    /// Closes the account, after Face ID. Returns why it did not, or nil when it
    /// did or when the person thought better of it.
    public func deleteAccount() async -> String? {
        guard let session, !isDeleting else { return nil }
        isDeleting = true
        defer { isDeleting = false }
        do {
            // The phone may be in someone else's hands.
            _ = try await parts.vault.open()
        } catch VaultError.cancelled {
            return nil
        } catch {
            return "That was not recognised, so nothing was changed."
        }
        guard session === self.session else { return nil }
        do {
            let reply = try await session.tools.call(DeleteSaldimaAccount())
            await forget(session)
            notice = .accountClosing(
                until: parts.when.shortDay(reply.purgeAfter.date, now: parts.clock.now()),
                isBilledByApple: reply.appleSubscriptionActive)
            return nil
        } catch ClientError.signedOut {
            await signedOutByServer(session)
            return nil
        } catch ClientError.notOffered {
            return "Accounts cannot be deleted from the app yet. Nothing was changed."
        } catch let failure as ToolFailure {
            return failure.message
        } catch {
            return "Saldima did not answer. Your account may be locked already, so look for our email before you try again."
        }
    }

    private func signedOutByServer(_ ended: Session) async {
        // A reply from before a lock or a new sign-in says nothing about now.
        guard session === ended else { return }
        await forget(ended)
        notice = .signedOutByServer
    }

    /// Removes the sign-in and the offline copy. Failing here leaves only data
    /// that nothing can open.
    private func forget(_ session: Session) async {
        try? await session.cache.erase()
        try? await lock.signOut()
    }

    private func lockChanged(to state: LockController.State) {
        guard case .unlocked(let secret) = state else { return session = nil }
        let opened = Weak<Session>()
        let session = Session(secret: secret, fresh: fresh, parts: parts) { [weak self] in
            guard let self, let session = opened.value else { return }
            Task { await self.signedOutByServer(session) }
        }
        opened.value = session
        self.session = session
        notice = nil
    }
}

@MainActor
private final class Weak<Value: AnyObject> {
    weak var value: Value?
}
