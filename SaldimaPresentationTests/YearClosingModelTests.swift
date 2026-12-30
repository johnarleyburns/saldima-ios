// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// It is June 16, 2027, so the year that ended last is 2026.
@MainActor
@Suite("Closing a year, on the screen")
struct YearClosingModelTests {
    private let phone = Phone()
    private let tools: LocalBook
    private let overview: OverviewModel

    init() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/close-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Close.gnucash", clock: phone.clock, ids: phone.ids)
        tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
    }

    private func new() -> YearClosingModel {
        YearClosingModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when) { [overview] in await overview.refreshAfterChange() }
    }

    private func texts(_ model: YearClosingModel) -> [String] { model.lines.map { $0.title + " " + $0.amount } }

    @Test("it says what would move, closes, and takes it back")
    func closes() async throws {
        let model = new()
        #expect(model.day.rawValue == "2026-12-31" && !model.isKnown && model.words == "Closing Entries")
        model.pickedDate = try #require(phone.when.date(of: Day("2025-12-31")!))
        await model.load()
        #expect(texts(model) == ["Income $5,012.34", "Income \u{20AC}850.50", "Expenses $105.00", "Expenses \u{20AC}320.00", "Expenses \u{A5}1,200"])
        #expect(!model.canClose && model.past.isEmpty && model.name(on: .income) == "Choose" && model.equity?.name == "Equity")
        #expect(model.choices(search: "").sections.flatMap(\.rows).map(\.name).sorted() == ["Earned", "Earned in euros", "Equity", "Spent"])
        func id(_ name: String) throws -> Guid { try #require(overview.overview?.accounts.first { $0.name == name }?.id) }
        model.choose(try id("Earned"), for: .income)
        #expect(model.name(on: .expenses) == "Earned" && model.canClose)
        model.choose(try id("Spent"), for: .expenses)
        #expect(model.name(on: .income) == "Earned" && model.name(on: .expenses) == "Spent")
        await model.close()
        #expect(model.problem == nil && model.lines.isEmpty && !model.canClose && model.past.map(\.words) == ["Closing Entries"])
        #expect(overview.overview?.accounts.first { $0.name == "Salary" }?.balance.rawValue == "0.00")

        // The next year it knows where to, and that one shows by itself.
        let next = new()
        await next.load()
        #expect(next.name(on: .income) == "Earned" && next.name(on: .expenses) == "Spent" && texts(next) == ["Expenses $19.00", "Expenses \u{20AC}10.00"])
        // The reports still show the year that was closed.
        let report = ReportModel(.incomeStatement, tools: tools, clock: phone.clock, when: phone.when)
        report.choose(.custom)
        (report.pickedFrom, report.pickedTo) = (try #require(phone.when.date(of: Day("2025-01-01")!)), model.pickedDate)
        await report.load()
        #expect(report.html(isRightToLeft: false).contains("4,012.34"))

        await next.reopen(try #require(next.past.first).id)
        #expect(next.past.isEmpty && next.problem == nil && next.name(on: .income) == "Earned")
        await model.load()
        #expect(model.lines.count == 5)
        await next.reopen(Day("2025-12-31")!)
        #expect(next.problem == "There is nothing to close on that day.")
    }

    @Test("a book is checked first and repaired when that is wanted")
    func repairs() async throws {
        let sound = BookCheckModel(tools: tools) {}
        await sound.check()
        #expect(sound.found.isEmpty && sound.notice == "Everything in this book adds up.")
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/broken-desktop.gnucash")
        let book = try await phone.books.add(Data(contentsOf: url), named: "Broken.gnucash", clock: phone.clock, ids: phone.ids)
        _ = try await tools.call(SwitchBook(bookId: book.id))
        let model = BookCheckModel(tools: tools) { [overview] in await overview.startOver() }
        await model.check()
        #expect(model.found == ["Do not add up: 4", "Without a known account: 2", "Two amounts in one currency: 1", "Empty: 1"] && model.notice == nil)
        await model.repair()
        #expect(model.found.isEmpty && model.notice == "The book is repaired.")
        #expect(overview.overview?.accounts.contains { $0.name == "Orphan-USD" } == true)
        await model.check()
        #expect(model.notice == "Everything in this book adds up.")
    }
}
