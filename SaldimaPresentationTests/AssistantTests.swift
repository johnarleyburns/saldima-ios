// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaCore
import SaldimaPresentation

@Suite("Asking an assistant")
struct AssistantTests {
    private let id = Guid("a1" + String(repeating: "0", count: 30))!

    @Test("names the record and its book, and nothing that is in it")
    func text() {
        let subject = AskSubject.transaction(id, book: "main")
        #expect(subject.text(" Is this deductible? ")
            == "Using Saldima, look at transaction \(id.rawValue) in book main. Is this deductible?")
        #expect(subject.text("  ") == subject.text(subject.usual))
        #expect(AskSubject.account(id, book: "main").text("Why?").contains("account \(id.rawValue)"))
    }

    @Test("the question arrives exactly as it was typed", arguments: Assistant.allCases)
    func link(assistant: Assistant) throws {
        let question = "Tax & tip: 5+5=10? #1, 100% \u{E9}\u{1F9FE}\nnew line"
        let link = assistant.link(question)
        let parts = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "https")
        #expect(parts.fragment == nil)
        #expect(parts.queryItems == [URLQueryItem(name: "q", value: question)])
        // Many servers read a bare plus as a space.
        #expect(!link.absoluteString.contains("+"))
    }

    @Test("each opens its own site")
    func hosts() {
        #expect(Assistant.chatGPT.link("x").absoluteString == "https://chatgpt.com/?q=x")
        #expect(Assistant.claude.link("x").absoluteString == "https://claude.ai/new?q=x")
    }
}
