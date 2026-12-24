// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaTestKit

private let id = Guid(String(repeating: "a", count: 32))!

/// Hands out "t1", then "t2" once "t1" is refused.
private final class TwoTokens: AccessTokens {
    let refused = Mutex<[String]>([])
    func current() async throws -> String { "t1" }
    func replacing(_ token: String) async throws -> String {
        refused.withLock { $0.append(token) }
        return "t2"
    }
}

private func authorization(_ request: HTTPRequest) -> String? { request.headers["Authorization"] }

@Suite("MCP client")
struct MCPClientTests {
    @Test("calls a tool the way the server expects, and reads the reply")
    func success() async throws {
        let overview = try ContractFixtures.reply("get_overview")
        let transport = FakeTransport { _ in .tool(overview) }
        let client = MCPClient(transport: transport, tokens: TwoTokens())
        let reply = try await client.call(GetOverview())
        #expect(reply.book.name == "Alder Lane Insurance")

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.url == SaldimaServer.mcp)
        #expect(authorization(request) == "Bearer t1")
        #expect(request.headers["Content-Type"] == "application/json")
    }

    @Test("sends the tool's name and arguments in the envelope")
    func envelope() async throws {
        let activity = try ContractFixtures.reply("get_account_activity")
        let transport = FakeTransport { _ in .tool(activity) }
        let client = MCPClient(transport: transport, tokens: TwoTokens())
        _ = try await client.call(GetAccountActivity(accountId: id, cursor: "say \"hi\""))
        let body = try #require(transport.requests.first?.body)
        let message = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(message["jsonrpc"] as? String == "2.0")
        #expect(message["method"] as? String == "tools/call")
        let params = try #require(message["params"] as? [String: Any])
        #expect(params["name"] as? String == "get_account_activity")
        let arguments = try #require(params["arguments"] as? [String: String])
        #expect(arguments == ["account_id": id.rawValue, "cursor": "say \"hi\""])
    }

    @Test("a tool's refusal reaches the caller whole")
    func refusal() async throws {
        let client = MCPClient(
            transport: FakeTransport { _ in .refusal("conflict", "Already has one.") },
            tokens: TwoTokens()
        )
        await #expect(throws: ToolFailure(code: .conflict, message: "Already has one.", retryable: false)) {
            try await client.call(GetOverview())
        }
    }

    @Test("a refused token is replaced once, and the same call sent again")
    func replacesToken() async throws {
        let overview = try ContractFixtures.reply("get_overview")
        let transport = FakeTransport { request in
            request.headers["Authorization"] == "Bearer t2" ? .tool(overview) : HTTPResponse(status: 401)
        }
        let tokens = TwoTokens()
        _ = try await MCPClient(transport: transport, tokens: tokens).call(GetOverview())
        #expect(tokens.refused.withLock { $0 } == ["t1"])
        #expect(transport.requests.map(authorization) == ["Bearer t1", "Bearer t2"])
        #expect(transport.requests[0].body == transport.requests[1].body)
    }

    @Test("a second refusal is not a sign-out, and not a loop")
    func refusedTwice() async throws {
        let transport = FakeTransport { _ in HTTPResponse(status: 401) }
        await #expect(throws: ClientError.unavailable(status: 401)) {
            try await MCPClient(transport: transport, tokens: TwoTokens()).call(GetOverview())
        }
        #expect(transport.requests.count == 2)
    }

    @Test("every other kind of failure has a name", arguments: [
        (HTTPResponse(status: 503), ClientError.unavailable(status: 503)),
        (HTTPResponse(status: 429), .unavailable(status: 429)),
        (HTTPResponse(status: 302), .unavailable(status: 302)),
        (.json("<html>"), .badReply),
        (.json(""), .badReply),
        (.json(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"Unknown tool: x"}}"#), .notOffered),
        (.json(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32603,"message":"Internal error"}}"#), .badReply),
        (.json(#"{"jsonrpc":"2.0","id":1,"result":{"structuredContent":{"contract_version":1}}}"#), .badReply),
        (.json(#"{"jsonrpc":"2.0","id":1,"result":{"isError":true,"structuredContent":{}}}"#), .badReply),
    ])
    func failures(response: HTTPResponse, expected: ClientError) async throws {
        let client = MCPClient(transport: FakeTransport { _ in response }, tokens: TwoTokens())
        await #expect(throws: expected) { try await client.call(GetOverview()) }
    }

    @Test("silence is one error, whatever caused it")
    func silence() async throws {
        struct TimedOut: Error {}
        let client = MCPClient(transport: FakeTransport { _ in throw TimedOut() }, tokens: TwoTokens())
        await #expect(throws: ClientError.unreachable) { try await client.call(GetOverview()) }
    }

    @Test("giving up is not a failure")
    func cancelled() async throws {
        let client = MCPClient(
            transport: FakeTransport { _ in throw CancellationError() }, tokens: TwoTokens())
        await #expect(throws: CancellationError.self) { try await client.call(GetOverview()) }
    }

    @Test("a server too new for this app is reported as that")
    func newer() async throws {
        let client = MCPClient(
            transport: FakeTransport { _ in .tool(Data(#"{"contract_version":2}"#.utf8)) },
            tokens: TwoTokens()
        )
        await #expect(throws: ContractError.appTooOld(serverVersion: 2)) {
            try await client.call(GetOverview())
        }
    }

    @Test("a receipt's picture arrives beside the reply")
    func image() async throws {
        let receipt = try ContractFixtures.reply("get_receipt")
        let client = MCPClient(
            transport: FakeTransport { _ in
                .tool(receipt, extraContent: #",{"type":"image","data":"AQID","mimeType":"image/png"}"#)
            },
            tokens: TwoTokens()
        )
        let result = try await client.callWithImages(GetReceipt(transactionId: id))
        #expect(result.reply.mimeType == "image/png")
        #expect(result.images.map(\.data) == [Data([1, 2, 3])])
    }
}
