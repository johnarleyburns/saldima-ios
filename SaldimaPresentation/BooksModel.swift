// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The books on this phone, and going from one to another.
@MainActor
@Observable
public final class BooksModel {
    public private(set) var books: [BookSummary] = []
    public private(set) var isSwitching = false
    /// Why the last switch did not work. The view clears it once it was read.
    public var problem: String?

    private let tools: any ToolCaller
    private let overview: OverviewModel

    public init(tools: any ToolCaller, overview: OverviewModel) {
        self.tools = tools
        self.overview = overview
    }

    public var canSwitch: Bool { books.count > 1 }

    /// The one whose numbers are on the screen.
    public var openId: String? { overview.overview?.book.id }

    /// Quietly: without the list there is only no menu.
    public func load() async {
        do {
            books = try await tools.call(ListBooks()).books
        } catch {}
    }

    public func open(_ id: String) async {
        guard !isSwitching, id != openId else { return }
        isSwitching = true
        problem = nil
        defer { isSwitching = false }
        do {
            _ = try await tools.call(SwitchBook(bookId: id))
            await overview.startOver()
        } catch {
            // The switch may have happened and only the answer was lost, so ask
            // which book this is before saying that it did not work.
            await overview.refresh()
            if openId != id { problem = Self.explanation(of: error) }
            await load()
        }
    }

    private static func explanation(of error: any Error) -> String? {
        if let failure = error as? ToolFailure, failure.code == .notFound {
            return say("That book is no longer on this iPhone.")
        }
        return switch LoadTrouble(error) {
        case nil: nil
        case .offline: say("No connection. Try again when you are online.")
        case .serverBusy: say("Saldima is not answering. Try again in a minute.")
        case .refused(let message): message
        case .unexpected: say("That did not work. Please try again.")
        }
    }
}
