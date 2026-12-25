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
