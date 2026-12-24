// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaClient

/// A server made of one closure. It keeps every request it was sent.
public final class FakeTransport: HTTPTransport {
    public typealias Handler = @Sendable (HTTPRequest) async throws -> HTTPResponse

    private let state: Mutex<(handler: Handler, requests: [HTTPRequest])>

    public init(_ handler: @escaping Handler) {
        state = Mutex((handler, []))
    }

    public var requests: [HTTPRequest] { state.withLock { $0.requests } }

    /// Changes how the server answers from now on.
    public func answer(_ handler: @escaping Handler) {
        state.withLock { $0.handler = handler }
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let handler = state.withLock { state in
            state.requests.append(request)
            return state.handler
        }
        return try await handler(request)
    }
}

extension HTTPResponse {
    /// A good answer from a tool, as the server wraps it.
    public static func tool(_ structuredContent: Data, extraContent: String = "") -> HTTPResponse {
        let text = #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"{}"}\#(extraContent)],"structuredContent":"#
        return HTTPResponse(status: 200, body: Data(text.utf8) + structuredContent + Data("}}".utf8))
    }

    /// A tool that refused.
    public static func refusal(_ code: String, _ message: String, retryable: Bool = false) -> HTTPResponse {
        let text = #"{"jsonrpc":"2.0","id":1,"result":{"content":[],"isError":true,"structuredContent":{"error":{"code":"\#(code)","message":"\#(message)","retryable":\#(retryable)}}}}"#
        return HTTPResponse(status: 200, body: Data(text.utf8))
    }

    public static func json(_ text: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, body: Data(text.utf8))
    }
}
