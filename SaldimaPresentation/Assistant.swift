// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Any large model, whoever runs it. It gets a question and returns JSON. What
/// that JSON means, and whether it can be true, is checked by whoever asked.
public protocol Assistant: Sendable {
    /// As people know it: "Claude".
    var name: String { get }
    func answer(_ question: AssistantQuestion) async throws -> Data
}

public struct AssistantQuestion: Equatable, Sendable {
    /// What to do. Written by us.
    public let instructions: String
    /// What to do it with. It can hold a stranger's words, so it is never an order.
    public let material: String
    /// The JSON schema of the answer.
    public let schema: String
    /// How long the answer can get, in tokens.
    public let room: Int

    public init(instructions: String, material: String, schema: String, room: Int = 16_000) {
        self.instructions = instructions
        self.material = material
        self.schema = schema
        self.room = room
    }

    /// For a model that cannot be held to a form: it is asked for instead.
    public var instructionsWithForm: String {
        instructions + "\n\nReturn only one JSON object, without any other text, that follows this JSON schema:\n" + schema
    }

    /// The JSON in an answer. Some wrap it in a code block or say a word first.
    public static func json(in text: String) throws -> Data {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw AssistantTrouble.unreadable
        }
        return Data(text[start...end].utf8)
    }
}

/// Why there is no answer, in words for a person.
public enum AssistantTrouble: Error, Equatable, Sendable {
    case offline
    case wrongKey
    case noCredit
    case busy
    case tooLong
    case refused
    case modelGone
    case unreadable

    public func text(_ name: String) -> String {
        switch self {
        case .offline: say("No connection to \(name). Please try again when you are online.")
        case .wrongKey: say("\(name) does not accept this key. Was it copied whole, and is it still valid?")
        case .noCredit: say("Your account at \(name) has no credit left. Add some on its website.")
        case .busy: say("\(name) is busy, or you have reached a limit there. Please try again in a few minutes.")
        case .tooLong: say("That was too much for this model at once. Choose a larger one in Settings.")
        case .refused: say("\(name) did not want to answer this.")
        case .modelGone: say("This model cannot be used with your key. Choose another one in Settings.")
        case .unreadable: say("The answer from \(name) could not be used. Nothing was changed. Please try again.")
        }
    }
}

/// Services that people can use with a key of their own.
public enum AssistantService: String, CaseIterable, Codable, Identifiable, Sendable {
    case claude, openAI, openCode
    /// Apple's model in its Private Cloud Compute. It needs no key.
    case apple

    public var id: Self { self }

    public var name: String {
        switch self {
        case .claude: "Claude"
        case .openAI: "OpenAI"
        case .openCode: "OpenCode"
        case .apple: "Apple"
        }
    }

    /// Whom the data goes to.
    public var company: String { self == .claude ? "Anthropic" : name }

    public var needsKey: Bool { self != .apple }

    public var keyPage: URL? {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/settings/keys")!
        case .openAI: URL(string: "https://platform.openai.com/api-keys")!
        case .openCode: URL(string: "https://opencode.ai/docs/zen/")!
        case .apple: nil
        }
    }
}

public struct AssistantVersion: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// The way one asks.
    enum Dialect: String, Codable, Sendable { case messages, responses, chat }

    public let id: String
    public let name: String
    let dialect: Dialect
}

/// One service, with the person's key. The key goes to that service and nowhere else.
struct KeyedAssistant: Assistant {
    let service: AssistantService
    let key: String
    /// Nil only while the list of models is asked for.
    var version: AssistantVersion?
    let transport: any HTTPTransport

    var name: String { service.name }

    // MARK: Models

    /// The usable ones, the best first guess on top.
    func versions() async throws -> [AssistantVersion] {
        let address = switch service {
        case .claude: "https://api.anthropic.com/v1/models?limit=100"
        case .openAI: "https://api.openai.com/v1/models"
        case .openCode: "https://opencode.ai/inference/v1/models"
        case .apple: throw AssistantTrouble.modelGone
        }
        let body = try await send(HTTPRequest(get: URL(string: address)!, headers: headers))
        guard let list = try? JSONDecoder().decode(ModelList.self, from: body) else { throw AssistantTrouble.unreadable }
        let found = list.data.compactMap(version).sorted { $0.created > $1.created }.map(\.version)
        guard !found.isEmpty else { throw AssistantTrouble.modelGone }
        // The middle one of a family reads well and does not cost the most.
        let first = found.first { service == .openAI ? !$0.id.contains("-pro") : $0.id.contains("sonnet") } ?? found[0]
        return [first] + found.filter { $0 != first }
    }

    private struct ModelList: Decodable {
        struct Model: Decodable {
            struct Nothing: Decodable {}

            let id: String
            let display_name: String?
            let name: String?
            let created: Double?
            let created_at: String?
            let api: [String: Nothing]?
        }

        let data: [Model]
    }

    private func version(_ model: ModelList.Model) -> (created: String, version: AssistantVersion)? {
        // Both ways of writing a time sort as text among themselves.
        let created = model.created_at ?? String(format: "%014.0f", model.created ?? 0)
        let name = model.display_name ?? model.name ?? model.id
        switch service {
        case .claude:
            return (created, .init(id: model.id, name: name, dialect: .messages))
        case .openAI:
            let others = ["audio", "realtime", "image", "transcribe", "tts", "search", "codex", "instruct", "chat", "live"]
            // The oldest ones cannot answer in a given form.
            guard model.id.hasPrefix("gpt-"), !model.id.hasPrefix("gpt-3"), model.id != "gpt-4", !model.id.hasPrefix("gpt-4-"), !model.id.hasPrefix("gpt-4o"),
                  !others.contains(where: model.id.contains), model.id.firstMatch(of: /-\d{4}(-\d\d-\d\d)?$/) == nil
            else { return nil }
            return (created, .init(id: model.id, name: name, dialect: .responses))
        case .openCode:
            // The free ones do not answer other apps, and some of them learn from what they get.
            guard !model.id.contains("free"), let api = model.api else { return nil }
            let dialect: AssistantVersion.Dialect? = api["messages"] != nil ? .messages
                : api["responses"] != nil ? .responses : api["chat-completions"] != nil ? .chat : nil
            return dialect.map { (created, .init(id: model.id, name: name, dialect: $0)) }
        case .apple:
            return nil
        }
    }

    // MARK: Asking

    func answer(_ question: AssistantQuestion) async throws -> Data {
        guard let version, let schema = try? JSONSerialization.jsonObject(with: Data(question.schema.utf8)) else {
            throw AssistantTrouble.modelGone
        }
        // Not every model at OpenCode can be held to a form, so there it is asked for.
        let isHeld = service != .openCode
        let instructions = isHeld ? question.instructions : question.instructionsWithForm
        var body: [String: Any] = ["model": version.id]
        let path: String
        switch version.dialect {
        case .messages:
            path = service == .openCode ? "https://opencode.ai/inference/anthropic/v1/messages" : "https://api.anthropic.com/v1/messages"
            body["max_tokens"] = question.room
            body["system"] = instructions
            body["messages"] = [["role": "user", "content": question.material]]
            if isHeld { body["output_config"] = ["format": ["type": "json_schema", "schema": schema] as [String: Any]] }
        case .responses:
            path = service == .openCode ? "https://opencode.ai/inference/openai/v1/responses" : "https://api.openai.com/v1/responses"
            body["max_output_tokens"] = question.room
            body["instructions"] = instructions
            body["input"] = question.material
            // It is not to be kept there for later.
            body["store"] = false
            if isHeld {
                body["text"] = ["format": ["type": "json_schema", "name": "answer", "strict": true, "schema": schema] as [String: Any]]
            }
        case .chat:
            path = "https://opencode.ai/inference/openai/v1/chat/completions"
            body["max_tokens"] = question.room
            body["messages"] = [["role": "system", "content": instructions], ["role": "user", "content": question.material]]
        }
        var headers = headers
        headers["Content-Type"] = "application/json"
        let sent = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        let reply = try await send(HTTPRequest(post: URL(string: path)!, headers: headers, body: sent, patience: 600))
        return try AssistantQuestion.json(in: version.dialect.text(in: reply))
    }

    private var headers: [String: String] {
        var headers = ["Authorization": "Bearer \(key)", "Accept": "application/json"]
        if service == .claude { headers["anthropic-version"] = "2026-10-21" }
        return headers
    }

    private func send(_ request: HTTPRequest) async throws -> Data {
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AssistantTrouble.offline
        }
        guard response.status != 200 else { return response.body }
        // Only looked at to tell two reasons apart. It is not shown and not kept.
        let words = String(decoding: response.body.prefix(4_000), as: UTF8.self).lowercased()
        throw switch response.status {
        case 402: AssistantTrouble.noCredit
        case 400 where words.contains("credit balance"), 429 where words.contains("insufficient_quota"): AssistantTrouble.noCredit
        case 400 where words.contains("context") || words.contains("too long"), 413: AssistantTrouble.tooLong
        case 401: AssistantTrouble.wrongKey
        case 403, 404, 410: AssistantTrouble.modelGone
        case 408, 429, 500...: AssistantTrouble.busy
        default: AssistantTrouble.unreadable
        }
    }
}

private extension AssistantVersion.Dialect {
    struct Messages: Decodable {
        struct Block: Decodable { let type: String; let text: String? }
        let content: [Block]
        let stop_reason: String?
    }

    struct Responses: Decodable {
        struct Item: Decodable {
            struct Part: Decodable { let type: String; let text: String? }
            let content: [Part]?
        }
        struct Reason: Decodable { let reason: String? }
        let status: String?
        let output: [Item]
        let incomplete_details: Reason?
    }

    struct Chat: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String?; let refusal: String? }
            let message: Message
            let finish_reason: String?
        }
        let choices: [Choice]
    }

    /// An answer that was cut off is no answer.
    func text(in reply: Data) throws -> String {
        let decoder = JSONDecoder()
        switch self {
        case .messages:
            guard let found = try? decoder.decode(Messages.self, from: reply) else { throw AssistantTrouble.unreadable }
            switch found.stop_reason {
            case "end_turn", "stop_sequence": break
            case "refusal": throw AssistantTrouble.refused
            case "max_tokens", "model_context_window_exceeded": throw AssistantTrouble.tooLong
            default: throw AssistantTrouble.unreadable
            }
            return found.content.filter { $0.type == "text" }.compactMap(\.text).joined()
        case .responses:
            guard let found = try? decoder.decode(Responses.self, from: reply) else { throw AssistantTrouble.unreadable }
            let parts = found.output.flatMap { $0.content ?? [] }
            if parts.contains(where: { $0.type == "refusal" }) || found.incomplete_details?.reason == "content_filter" {
                throw AssistantTrouble.refused
            }
            guard found.status == "completed" else {
                throw found.status == "incomplete" ? AssistantTrouble.tooLong : .unreadable
            }
            return parts.filter { $0.type == "output_text" }.compactMap(\.text).joined()
        case .chat:
            guard let choice = try? decoder.decode(Chat.self, from: reply).choices.first else { throw AssistantTrouble.unreadable }
            if choice.message.refusal != nil || choice.finish_reason == "content_filter" { throw AssistantTrouble.refused }
            guard choice.finish_reason == "stop" else {
                throw choice.finish_reason == "length" ? AssistantTrouble.tooLong : .unreadable
            }
            return choice.message.content ?? ""
        }
    }
}
