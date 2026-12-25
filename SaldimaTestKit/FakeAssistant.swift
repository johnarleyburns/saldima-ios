// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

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
