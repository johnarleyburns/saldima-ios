// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// A server with two books, which remembers the one it was switched to.
private final class TwoBooks: Sendable {
    let agency: Overview
    let rentals: Overview
    private let open = Mutex("agency")
    private let added = Mutex<[Overview.Book]>([])

    init(_ sample: Overview) {
        func book(_ id: String, _ name: String) -> Overview {
            Overview(
                contractVersion: sample.contractVersion,
                book: .init(id: id, name: name, currency: "USD"), asOf: sample.asOf,
                generatedAt: sample.generatedAt, totals: sample.totals, summary: sample.summary, accounts: sample.accounts,
                bank: sample.bank, freshness: sample.freshness)
        }
        agency = book("agency", "Alder Lane Insurance")
        rentals = book("rentals", "Harbor Rentals")
    }

    var all: [Overview.Book] { [agency.book, rentals.book] + added.withLock { $0 } }
    var current: Overview {
        let id = open.withLock { $0 }
        let book = all.first { $0.id == id } ?? agency.book
        return Overview(
            contractVersion: agency.contractVersion, book: book, asOf: agency.asOf,
            generatedAt: agency.generatedAt, totals: agency.totals, summary: agency.summary, accounts: agency.accounts,
            bank: agency.bank, freshness: agency.freshness)
    }

    func answer(_ call: any ToolCall) throws -> any Sendable {
        switch call {
        case is GetOverview: return current
        case is ListBooks:
            return ListBooks.Reply(books: all.map(summary))
        case let call as SwitchBook:
            guard let next = all.first(where: { $0.id == call.bookId }) else {
                throw ToolFailure(code: .notFound, message: "unknown", retryable: false)
            }
            open.withLock { $0 = call.bookId }
            return SwitchBook.Reply(
                bookId: next.id, name: next.name, templateId: "personal",
                template: "Personal", currency: "USD")
        default: throw ClientError.badReply
        }
    }

    private func summary(_ book: Overview.Book) -> BookSummary {
        BookSummary(
            bookId: book.id, name: book.name, templateId: "personal", template: "Personal",
            currency: "USD", createdAt: agency.generatedAt, active: book.id == current.book.id)
    }
}

@MainActor
@Suite("Switching books")
struct BooksModelTests {
    private let server: TwoBooks
    private let tools: FakeTools
    private let overview: OverviewModel
    private let model: BooksModel
    private let files = FakeCacheFiles()
    private let cache: SecureCache


    init() throws {
        let server = TwoBooks(
            try Contract.decoder().decode(Overview.self, from: ContractFixtures.reply("get_overview")))
        self.server = server
        tools = FakeTools { try server.answer($0) }
        let clock = ManualClock(Date(timeIntervalSince1970: 1_800_000_000))
        cache = SecureCache(
            files: files, cryptography: FakeCryptography(), clock: clock, key: Data(repeating: 1, count: 32))
        overview = OverviewModel(
            tools: tools, cache: cache, clock: clock)
        model = BooksModel(tools: tools, overview: overview)
    }

    private func start() async {
        await overview.load()
        await model.load()
    }

    @Test("goes to the other book and back")
    func thereAndBack() async {
        await start()
        #expect(model.canSwitch)
        #expect(model.books.map(\.name) == ["Alder Lane Insurance", "Harbor Rentals"])
        #expect(model.openId == "agency")
        await model.open("rentals")
        #expect(overview.bookName == "Harbor Rentals")
        #expect(model.openId == "rentals")
        #expect(!model.isSwitching)
        // The next launch starts with this book.
        #expect(await cache.kept(Overview.self, as: .overview)?.value.book.id == "rentals")
        await model.open("agency")
        #expect(overview.bookName == "Alder Lane Insurance")
        #expect(model.problem == nil)
    }

    @Test("a slow answer about the old book never replaces the new one")
    func late() async {
        await start()
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (asked, didAsk) = AsyncStream<Void>.makeStream()
        let server = server
        let first = Mutex(true)
        tools.answer { [agency = server.agency] call in
            if call is GetOverview, first.withLock({ value in defer { value = false }; return value }) {
                didAsk.finish()
                for await _ in gate {}
                return agency
            }
            return try server.answer(call)
        }
        let old = Task { await overview.refresh() }
        for await _ in asked {}
        await model.open("rentals")
        #expect(overview.bookName == "Harbor Rentals")
        release.finish()
        await old.value
        #expect(overview.bookName == "Harbor Rentals")
        #expect(!overview.isLoading)
        #expect(await cache.kept(Overview.self, as: .overview)?.value.book.id == "rentals")
    }

    @Test("the old book's numbers are never shown while the new one loads, or if it fails")
    func neverMixed() async {
        await start()
        let server = server
        tools.answer { call in
            if call is GetOverview { throw ClientError.unreachable }
            return try server.answer(call)
        }
        await model.open("rentals")
        #expect(overview.overview == nil)
        #expect(overview.trouble == .offline)
    }

    @Test("offline, it stays in the book that was open and says why")
    func offline() async {
        await start()
        tools.answer { _ in throw ClientError.unreachable }
        await model.open("rentals")
        #expect(overview.bookName == "Alder Lane Insurance")
        #expect(model.problem == "No connection. Try again when you are online.")
        #expect(model.canSwitch)
    }

    @Test("if only the answer was lost, it shows the book the server is really in")
    func lostAnswer() async {
        await start()
        let server = server
        tools.answer { call in
            let answer = try server.answer(call)
            if call is SwitchBook { throw ClientError.unreachable }
            return answer
        }
        await model.open("rentals")
        #expect(overview.bookName == "Harbor Rentals")
        #expect(model.problem == nil)
    }

    @Test("a book deleted elsewhere is explained")
    func gone() async {
        await start()
        await model.open("sold")
        #expect(overview.bookName == "Alder Lane Insurance")
        #expect(model.problem == "That book is no longer on this iPhone.")
    }

    @Test("choosing the open book asks nothing")
    func same() async {
        await start()
        let before = tools.calls.count
        await model.open("agency")
        #expect(tools.calls.count == before)
    }
}
