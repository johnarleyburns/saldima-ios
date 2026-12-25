// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

public struct HTTPRequest: Equatable, Sendable {
    public enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
    }

    public var method: Method
    public var url: URL
    public var headers: [String: String]
    public var body: Data

    public init(get url: URL, headers: [String: String] = [:]) {
        method = .get
        self.url = url
        self.headers = headers
        body = Data()
    }

    public init(post url: URL, headers: [String: String] = [:], body: Data = Data()) {
        method = .post
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Equatable, Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data = Data()) {
        self.status = status
        self.body = body
    }
}

/// The adapter must not keep cookies, write a cache, or carry a password to
/// another site.
///
/// Throws `CancellationError` when the caller gave up, and anything else when no
/// answer came: offline, timed out, or the connection was lost.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// Why a call did not work, when it was not the tool itself that refused
/// (`ToolFailure`) or a server too new to understand (`ContractError`).
public enum ClientError: Error, Equatable, Sendable {
    /// No answer came. The server may or may not have acted.
    case unreachable
    /// The server answered, but could not do it now.
    case unavailable(status: Int)
    /// The sign-in is over. The only way on is to sign in again.
    case signedOut
    /// The server broke the contract: a bug, not something to show in detail.
    case badReply
    /// The server does not have this tool, or it is switched off.
    case notOffered
    /// The phone could not keep the new sign-in safely, so it was not used.
    case cannotStore
}

extension HTTPTransport {
    /// Sends, and turns every kind of silence into one error.
    func answer(to request: HTTPRequest) async throws -> HTTPResponse {
        do {
            return try await send(request)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw ClientError.unreachable
        }
    }
}
