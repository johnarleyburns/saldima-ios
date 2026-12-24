// SPDX-License-Identifier: AGPL-3.0-only
import Synchronization

import SaldimaClient

/// Answers tool calls with ready-made replies.
public final class FakeTools: ToolCaller {
    public typealias Handler = @Sendable (any ToolCall) async throws -> any Sendable

    public struct WrongReply: Error {}

    private let state: Mutex<(handler: Handler, calls: [any ToolCall])>

    public init(_ handler: @escaping Handler) {
        state = Mutex((handler, []))
    }

    public var calls: [any ToolCall] { state.withLock { $0.calls } }

    public func answer(_ handler: @escaping Handler) {
        state.withLock { $0.handler = handler }
    }

    public func callWithImages<Call: ToolCall>(
        _ call: Call
    ) async throws -> (reply: Call.Reply, images: [ToolImage]) {
        let handler = state.withLock { state in
            state.calls.append(call)
            return state.handler
        }
        let answer = try await handler(call)
        if let reply = answer as? Call.Reply { return (reply, []) }
        if let both = answer as? (Call.Reply, [ToolImage]) { return both }
        throw WrongReply()
    }
}
