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
    /// How many seconds to wait for an answer, if that is not the usual.
    public var patience: Double?

    public init(get url: URL, headers: [String: String] = [:]) {
        method = .get
        self.url = url
        self.headers = headers
        body = Data()
    }

    public init(post url: URL, headers: [String: String] = [:], body: Data = Data(), patience: Double? = nil) {
        method = .post
        self.url = url
        self.headers = headers
        self.body = body
        self.patience = patience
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
/// (`ToolFailure`).
public enum ClientError: Error, Equatable, Sendable {
    /// No answer came. The server may or may not have acted.
    case unreachable
    /// The server answered, but could not do it now.
    case unavailable(status: Int)
    /// The answer makes no sense: a bug, not something to show in detail.
    case badReply
    /// Nothing answers this call.
    case notOffered
}
