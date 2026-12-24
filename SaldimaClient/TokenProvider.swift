// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Keeps one sign-in alive while the app is unlocked.
///
/// The server lets the old refresh token work until the new access token is
/// first used. So the new refresh token is stored before that access token is
/// handed to anyone: if the reply is lost, or storing fails, or the app dies in
/// between, the old one still works.
public actor TokenProvider: AccessTokens {
    /// Puts the refresh token where the next launch will find it.
    public typealias Store = @Sendable (_ refreshToken: String) async throws -> Void

    /// A token this close to its end may not survive the journey.
    private static let margin: Double = 60

    private let oauth: OAuthClient
    private let clock: any Clock
    private let store: Store

    private var refreshToken: String
    private var access: (token: String, expires: Date)?
    private var refreshing: Task<String, any Error>?
    private var isOver = false

    /// `fresh` is the pair a sign-in just produced. Without it the first call
    /// refreshes.
    public init(
        refreshToken: String,
        fresh: TokenPair? = nil,
        oauth: OAuthClient,
        clock: any Clock,
        store: @escaping Store
    ) {
        self.refreshToken = refreshToken
        self.oauth = oauth
        self.clock = clock
        self.store = store
        if let fresh {
            access = (fresh.accessToken, clock.now().addingTimeInterval(fresh.expiresIn))
        }
    }

    public func current() async throws -> String {
        if let access, access.expires.timeIntervalSince(clock.now()) > Self.margin {
            return access.token
        }
        return try await refresh()
    }

    public func replacing(_ token: String) async throws -> String {
        // Several calls can be refused together. The first one refreshes, and
        // the rest find a newer token here.
        if let access, access.token != token { return access.token }
        return try await refresh()
    }

    /// Signs this phone out on the server. After this no call works, even if the
    /// server could not be told.
    public func signOut() async throws {
        isOver = true
        access = nil
        refreshing?.cancel()
        // One that was already on its way may still win; wait for its token.
        _ = try? await refreshing?.value
        try await oauth.revoke(refreshToken)
    }

    /// One refresh at a time. It belongs to nobody in particular, so a screen
    /// that goes away does not cancel it for the others.
    private func refresh() async throws -> String {
        guard !isOver else { throw ClientError.signedOut }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await self.renew() }
        refreshing = task
        return try await task.value
    }

    private func renew() async throws -> String {
        defer { refreshing = nil }
        let pair: TokenPair
        do {
            pair = try await oauth.refresh(refreshToken)
        } catch ClientError.signedOut {
            isOver = true
            access = nil
            throw ClientError.signedOut
        }
        do {
            try await store(pair.refreshToken)
        } catch {
            throw ClientError.cannotStore
        }
        refreshToken = pair.refreshToken
        guard !isOver else { throw ClientError.signedOut }
        access = (pair.accessToken, clock.now().addingTimeInterval(pair.expiresIn))
        return pair.accessToken
    }
}
