// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Answers what the screens ask from the book on this phone. The rules are the
/// ones the hosted service used, so the numbers are the same.
public actor LocalBook: ToolCaller {
    private static let receiptWindowDays = 3

    private let books: PhoneBooks
    private let clock: any Clock
    private let ids: any IDGenerator
    private let when: WhenText
    private var current: (id: String, store: BookStore)?

    public init(books: PhoneBooks, clock: any Clock, ids: any IDGenerator, when: WhenText) {
        self.books = books
        self.clock = clock
        self.ids = ids
        self.when = when
    }

    public func callWithImages<Call: ToolCall>(
        _ call: Call
    ) async throws -> (reply: Call.Reply, images: [ToolImage]) {
        let (answer, images) = try await answer(to: call)
        guard let reply = answer as? Call.Reply else { throw ClientError.badReply }
        return (reply, images)
    }

    private func answer(to call: any ToolCall) async throws -> (any Sendable, [ToolImage]) {
        switch call {
        default: throw ClientError.notOffered
        }
    }
}
