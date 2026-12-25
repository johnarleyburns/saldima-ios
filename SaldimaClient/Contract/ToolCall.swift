// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// One thing a screen can ask the book on the phone, with what it takes and what it answers.
public protocol ToolCall: Encodable, Sendable {
    associatedtype Reply: Decodable & Sendable
    static var name: String { get }
}

/// The version of the closed web service whose calls and replies these are.
public enum Contract {
    public static let version = 1

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

/// What a tool says when it refuses. `message` is written to be shown.
public struct ToolFailure: Error, Decodable, Equatable, Sendable {
    public enum Code: String, OpenWord {
        case invalidArgument = "invalid_argument"
        case notFound = "not_found"
        case conflict
        case rateLimited = "rate_limited"
        case tooLarge = "too_large"
        case appOnly = "app_only"
        case bankUnreachable = "bank_unreachable"
        case bankTokenUsed = "bank_token_used"
        case `internal`
        case unknown
    }

    public let code: Code
    public let message: String
    public let retryable: Bool

    public init(code: Code, message: String, retryable: Bool) {
        self.code = code
        self.message = message
        self.retryable = retryable
    }

    private enum Keys: String, CodingKey { case error }
    private enum Fields: String, CodingKey { case code, message, retryable }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
            .nestedContainer(keyedBy: Fields.self, forKey: .error)
        code = try fields.decode(Code.self, forKey: .code)
        message = try fields.decode(String.self, forKey: .message)
        retryable = try fields.decode(Bool.self, forKey: .retryable)
    }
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
