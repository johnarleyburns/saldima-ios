// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaBook
import SaldimaPresentation

public actor FakeAssistantSecret: AssistantSecret {
    public private(set) var kept: String?

    public init() {}

    public func keep(_ text: String) { kept = text }
    public func text() -> String? { kept }
    public func forget() { kept = nil }
}

/// A model made of one closure. It keeps every question.
public final class FakeAssistant: Assistant {
    public let name = "Claude"
    private let answers: @Sendable (AssistantQuestion) throws -> String
    private let asked = Mutex<[AssistantQuestion]>([])

    public init(_ answers: @escaping @Sendable (AssistantQuestion) throws -> String) { self.answers = answers }

    public var questions: [AssistantQuestion] { asked.withLock { $0 } }

    public func answer(_ question: AssistantQuestion) async throws -> Data {
        asked.withLock { $0.append(question) }
        return Data(try answers(question).utf8)
    }
}

/// A PDF whose words follow its first line, with a form feed between pages.
public struct FakePages: StatementPages {
    public init() {}

    public func pages(of pdf: Data) throws -> [String] {
        let text = String(decoding: pdf, as: UTF8.self)
        guard !text.contains("LOCKED") else { throw ImportFormatError("This PDF is locked with a password.") }
        return text.split(separator: "\n", maxSplits: 1).last.map { $0.split(separator: "\u{C}").map(String.init) } ?? []
    }
}
