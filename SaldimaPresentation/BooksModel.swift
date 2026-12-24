// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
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
    public private(set) var isAdding = false
    /// Why the last new book was not made. The form shows it.
    public private(set) var addProblem: String?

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

    /// Quietly: without the list there is only no menu.
    public func load() async {
        do {
            books = try await tools.call(ListBooks()).books
        } catch ClientError.signedOut {
            onSignedOut()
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
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            // The switch may have happened and only the answer was lost, so ask
            // which book this is before saying that it did not work.
            await overview.refresh()
            if openId != id { problem = Self.explanation(of: error) }
            await load()
        }
    }

    /// Makes a book and opens it. False if there is none, and `addProblem` says why.
    public func add(name: String, template: BookTemplate, currency: String) async -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isAdding, !name.isEmpty else { return false }
        isAdding = true
        addProblem = nil
        defer { isAdding = false }
        let before = Set(books.map(\.id))
        do {
            let made = try await tools.call(CreateBook(name: name, template: template, currency: currency))
            await load()
            await open(made.bookId)
            return true
        } catch ClientError.signedOut {
            onSignedOut()
            return false
        } catch {
            // It may exist and only the answer was lost. Trying again would make
            // a second one, so look for it first.
            await load()
            if let made = books.first(where: { $0.name == name && !before.contains($0.id) }) {
                await open(made.id)
                return true
            }
            addProblem = Self.explanation(of: error)
            return false
        }
    }

    public func forgetAddProblem() {
        addProblem = nil
    }

    private static func explanation(of error: any Error) -> String? {
        if let failure = error as? ToolFailure, failure.code == .notFound {
            return "That book is no longer in your account."
        }
        return switch LoadTrouble(error) {
        case nil: nil
        case .offline: "No connection. Try again when you are online."
        case .serverBusy: "Saldima is not answering. Try again in a minute."
        case .refused(let message): message
        case .subscriptionNeeded, .appTooOld, .unexpected: "That did not work. Please try again."
        }
    }
}
