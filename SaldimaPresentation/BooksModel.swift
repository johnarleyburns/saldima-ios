// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaClient

/// The books in the account, and going from one to another.
@MainActor
@Observable
public final class BooksModel {
    public private(set) var books: [BookSummary] = []
    public private(set) var isSwitching = false
    /// Why the last switch did not work. The view clears it once it was read.
    public var problem: String?

    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let onSignedOut: @MainActor () -> Void

    public init(
        tools: any ToolCaller, overview: OverviewModel, onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.tools = tools
        self.overview = overview
        self.onSignedOut = onSignedOut
    }

    public var canSwitch: Bool { books.count > 1 }

    /// The one whose numbers are on the screen.
    public var openId: String? { overview.overview?.book.id }

    public func load() async {}

    public func open(_ id: String) async {}
}
