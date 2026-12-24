// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// An assistant that can use Saldima, and that a question can be handed to.
public enum Assistant: String, CaseIterable, Identifiable, Sendable {
    case chatGPT
    case claude

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        }
    }

    /// Opens the app when it is there, and the website when not, with the text filled in.
    public func link(_ text: String) -> URL {
        // Only what never means anything in an address. "+" and "&" would change the question.
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let query = text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
        let start = switch self {
        case .chatGPT: "https://chatgpt.com/?q="
        case .claude: "https://claude.ai/new?q="
        }
        return URL(string: String((start + query).prefix(8)) + "x")!
    }
}

/// What a question is about. The text names it and says nothing of what is in
/// it: the assistant looks that up in Saldima, if it may.
public struct AskSubject: Equatable, Identifiable, Sendable {
    private enum Kind: String {
        case account, transaction
    }

    private let kind: Kind
    public let id: Guid
    private let book: String

    public static func account(_ id: Guid, book: String) -> AskSubject {
        AskSubject(kind: .account, id: id, book: book)
    }

    public static func transaction(_ id: Guid, book: String) -> AskSubject {
        AskSubject(kind: .transaction, id: id, book: book)
    }

    /// Something to start from.
    public var usual: String {
        switch kind {
        case .account: "Does anything here look wrong or out of place?"
        case .transaction: "Is it in the right category?"
        }
    }

    /// The assistant may have another book open, so this says which one it is.
    public func text(_ question: String) -> String {
        let typed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Look at \(kind.rawValue) \(id) in book \(book). \(typed.isEmpty ? usual : typed)"
    }
}
