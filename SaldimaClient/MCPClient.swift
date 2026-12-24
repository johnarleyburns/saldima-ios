// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Where a call gets its access token.
public protocol AccessTokens: Sendable {
    func current() async throws -> String
    /// The server refused `token`. Returns a different one, or throws.
    func replacing(_ token: String) async throws -> String
}

/// A picture a tool sent beside its reply.
public struct ToolImage: Equatable, Sendable {
    public let data: Data
    public let mimeType: String

    public init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

/// What the screens call tools through.
public protocol ToolCaller: Sendable {
    func callWithImages<Call: ToolCall>(
        _ call: Call
    ) async throws -> (reply: Call.Reply, images: [ToolImage])
}

extension ToolCaller {
    public func call<Call: ToolCall>(_ call: Call) async throws -> Call.Reply {
        try await callWithImages(call).reply
    }
}

/// Calls tools on the server. It keeps nothing between calls: the server has no
/// sessions, so there is no `initialize` to wait for.
public struct MCPClient: ToolCaller {
    /// Must be one the server still lists; see the web repo's `MCP_PROTOCOL_VERSION`.
    static let protocolVersion = "2025-11-25"

    private let transport: any HTTPTransport
    private let tokens: any AccessTokens

    public init(transport: any HTTPTransport, tokens: any AccessTokens) {
        self.transport = transport
        self.tokens = tokens
    }

    public func callWithImages<Call: ToolCall>(
        _ call: Call
    ) async throws -> (reply: Call.Reply, images: [ToolImage]) {
        let body = try Self.body(for: call)
        let token = try await tokens.current()
        var response = try await send(body, token: token)
        if response.status == 401 {
            response = try await send(body, token: tokens.replacing(token))
        }
        guard response.status == 200 else {
            throw ClientError.unavailable(status: response.status)
        }
        return try Self.read(response.body, as: Call.Reply.self)
    }

    private func send(_ body: Data, token: String) async throws -> HTTPResponse {
        try await transport.answer(to: HTTPRequest(
            post: SaldimaServer.mcp,
            headers: [
                "Authorization": "Bearer \(token)",
                "Content-Type": "application/json",
                "Accept": "application/json, text/event-stream",
                "MCP-Protocol-Version": Self.protocolVersion,
            ],
            body: body
        ))
    }

    /// The envelope's own names are not snake case, so it is written around the
    /// encoded arguments. Tool names are constants of ours.
    private static func body<Call: ToolCall>(for call: Call) throws -> Data {
        let start = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(Call.name)","arguments":"#
        return try Data(start.utf8) + Contract.encoder().encode(call) + Data("}}".utf8)
    }

    private struct Envelope<Content: Decodable>: Decodable {
        struct Result: Decodable {
            let structuredContent: Content
            let content: [Block]?
        }

        struct Block: Decodable {
            let type: String
            let data: String?
            let mimeType: String?
        }

        let result: Result
    }

    private struct Outcome: Decodable {
        struct Result: Decodable {
            let isError: Bool?
        }

        /// Missing when the server answered with a JSON-RPC error: an unknown
        /// tool, or a bug.
        let result: Result?
        let error: Failure?

        struct Failure: Decodable {
            let code: Int
            let message: String
        }

        /// The server's words for a tool that it does not have, or has switched off.
        var isUnknownTool: Bool { error?.code == -32602 && error?.message.hasPrefix("Unknown tool") == true }
    }

    private static func read<Reply: Decodable>(
        _ body: Data,
        as _: Reply.Type
    ) throws -> (reply: Reply, images: [ToolImage]) {
        let decoder = Contract.decoder()
        do {
            let outcome = try decoder.decode(Outcome.self, from: body)
            guard let result = outcome.result else {
                throw outcome.isUnknownTool ? ClientError.notOffered : ClientError.badReply
            }
            if result.isError == true {
                throw try decoder.decode(Envelope<ToolFailure>.self, from: body).result.structuredContent
            }
            let good = try decoder.decode(Envelope<Reply>.self, from: body).result
            let images = (good.content ?? []).compactMap { block -> ToolImage? in
                guard block.type == "image", let mimeType = block.mimeType,
                      let data = block.data.flatMap({ Data(base64Encoded: $0) })
                else { return nil }
                return ToolImage(data: data, mimeType: mimeType)
            }
            return (good.structuredContent, images)
        } catch is DecodingError {
            // The details could quote someone's book, so they stop here.
            throw ClientError.badReply
        }
    }
}
