// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaClient

/// Issues and checks tokens by the server's own rules: an old refresh token works
/// until the new pair is used, and after that it ends the whole sign-in.
public final class FakeTokenServer: Sendable {
    public struct State: Sendable {
        var issued = 0
        var previous: Int?
        var isNewestUsed = true
        public var isRevoked = false
        var expiredBelow = 0
        public var refreshes = 0
        /// Answers the next refresh with this, after having acted on it or not.
        public var trouble: Trouble?
        var reply = HTTPResponse(status: 200)
    }

    public enum Trouble: Sendable {
        case replyLost
        case neverArrived
        case status(Int)
    }

    public struct Lost: Error {
        public init() {}
    }

    private let state = Mutex(State())

    public init() {}

    public var snapshot: State { state.withLock { $0 } }
    public func cause(_ trouble: Trouble?) { state.withLock { $0.trouble = trouble } }
    /// What every tool call with a good token is answered.
    public func reply(_ reply: HTTPResponse) { state.withLock { $0.reply = reply } }
    public func revoke() { state.withLock { $0.isRevoked = true } }
    /// Makes every access token issued so far stop working.
    public func expireAccess() { state.withLock { $0.expiredBelow = $0.issued + 1 } }

    public func respond(to request: HTTPRequest) throws -> HTTPResponse {
        switch request.url.path {
        case "/oauth/token": try refresh(request)
        case "/oauth/revoke": revoked()
        default: use(request)
        }
    }

    private func revoked() -> HTTPResponse {
        revoke()
        return HTTPResponse(status: 200)
    }

    /// A new sign-in starts with a clean slate.
    private func signedIn() -> HTTPResponse {
        state.withLock { state in
            let reply = state.reply
            state = State()
            state.reply = reply
            return .json(#"{"access_token":"access-0","refresh_token":"refresh-0","expires_in":3600}"#)
        }
    }

    private func refresh(_ request: HTTPRequest) throws -> HTTPResponse {
        let body = String(decoding: request.body, as: UTF8.self)
        if body.contains("grant_type=authorization_code") { return signedIn() }
        let given = body.split(separator: "&").first { $0.hasPrefix("refresh_token=") }
        let number = given.flatMap { Int($0.dropFirst("refresh_token=refresh-".count)) }
        return try state.withLock { state in
            let trouble = state.trouble
            state.trouble = nil
            state.refreshes += 1
            if case .neverArrived = trouble { throw Lost() }
            if case .status(let status) = trouble { return HTTPResponse(status: status) }
            let isNewest = number == state.issued
            let isRetry = number == state.previous && !state.isNewestUsed
            guard let number, !state.isRevoked, isNewest || isRetry else {
                state.isRevoked = true
                return .json(#"{"error":"invalid_grant"}"#, status: 400)
            }
            state.previous = number
            state.issued = max(state.issued, number) + 1
            state.isNewestUsed = false
            if case .replyLost = trouble { throw Lost() }
            let next = state.issued
            return .json(
                #"{"access_token":"access-\#(next)","refresh_token":"refresh-\#(next)","expires_in":3600,"token_type":"Bearer"}"#)
        }
    }

    private func use(_ request: HTTPRequest) -> HTTPResponse {
        let number = request.headers["Authorization"].flatMap { Int($0.dropFirst("Bearer access-".count)) }
        return state.withLock { state in
            guard let number, number == state.issued, number >= state.expiredBelow, !state.isRevoked else {
                return HTTPResponse(status: 401)
            }
            state.isNewestUsed = true
            return state.reply
        }
    }
}
