// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// What GnuCash 5.16 expects from the plans in `schedule-desktop.gnucash`, from scripts/forecast-answers.py.
@Suite("What is planned")
struct ForecastReportTests {
    struct Case: Decodable {
        let report: String
        let options: [String: AccountReportTests.Choice]
        let rows: [[ChartReportTests.Cell]]

        func text(_ key: String) -> String { if case .text(let text) = options[key] { text } else { "" } }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func cases(_ report: String) throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/forecasts.json"))).filter { $0.report == report }
    }

    private func open() throws -> BookStore { try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/schedule-desktop.gnucash")) }

    @Test("each day has what GnuCash plans for it: two days a month, weekends, the last Friday, and a limited number")
    func planned() async throws {
        let store = try open(), all = try cases("Future Scheduled Transactions Summary")
        #expect(all.count > 140)
        var ids: [String: (id: Guid, isTurned: Bool)] = [:]
        func walk(_ accounts: [Account]) {
            for one in accounts {
                ids[one.name] = (one.guid, ["INCOME", "EQUITY", "CREDIT", "LIABILITY"].contains(one.accountType))
                walk(one.children)
            }
        }
        walk(try await store.accounts())
        for one in all {
            let sums = try await store.plannedChanges(from: one.text("General/Start Date"), to: one.text("General/End Date"))
            for row in one.rows.dropFirst() {
                let cells = row.compactMap { if case .text(let text) = $0, !text.isEmpty { text } else { nil } }
                guard cells.count == 2, let account = ids[cells[0]] else { continue }
                let sum = sums[account.id] ?? .zero, right = try Money.parseExact(cells[1].filter { $0 != "$" && $0 != "," })
                #expect(try Money.subtract(account.isTurned ? sum.negated() : sum, right).num == 0, "\(cells[0]) \(one.options)")
            }
        }
        await store.close()
    }

    @Test("the balance of tomorrow, and the least it will be")
    func balances() async throws {
        let store = try open(), all = try cases("Balance Forecast")
        #expect(all.count > 50)
        var ids: [String: Guid] = [:]
        func walk(_ accounts: [Account]) { for one in accounts { ids[one.name] = one.guid; walk(one.children) } }
        walk(try await store.accounts())
        let steps: [String: ChartOptions.Step] = [
            "DayDelta": .day, "WeekDelta": .week, "TwoWeekDelta": .twoWeeks, "MonthDelta": .month, "QuarterDelta": .quarter, "HalfYearDelta": .halfYear, "YearDelta": .year,
        ]
        for one in all {
            guard case .names(let names) = one.options["Accounts/Accounts"] else { continue }
            let points = try await store.forecast(
                of: Set(names.compactMap { ids[$0] }), from: one.text("General/Start Date"), to: one.text("General/End Date"), steps[one.text("General/Interval")] ?? .day,
                countsFirstDayTwice: true)
            func row(_ name: String, _ amount: (ForecastPoint) -> Money) throws -> [ChartReportTests.Cell] {
                [.text(name)] + (try points.map { .number(try #require(Double(amount($0).formatted(fraction: 100)))) })
            }
            var mine: [[ChartReportTests.Cell]] = [[.text("Date")] + points.map { .text($0.day) }]
            if case .yes(true) = one.options["Display/Show future minimum"] { mine.append(try row("Minimum", \.lowest)) }
            mine.append(try row("Balance", \.balance))
            #expect(mine == one.rows, "\(one.options)")
        }
        await store.close()
    }

    @Test("what is planned for the first day counts once")
    func once() async throws {
        let store = try open(), rent = try #require(try await store.accounts().first { $0.name == "Expenses" }?.children.first { $0.name == "Rent" }?.guid)
        // On April 1: 1,200.00 paid, 10.00 planned for February 28, and today's 1,200.00.
        let point = try await store.forecast(of: [rent], from: "2026-04-01", to: "2026-04-01").first
        #expect(try point?.balance == Money(num: 2410, denom: 1))
        await store.close()
    }

    @Test("a plan that the app writes has the name by which GnuCash finds it, and its number of times goes down")
    func written() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Book.gnucash")
        try FileManager.default.copyItem(at: Self.root.appendingPathComponent("Fixtures/books/schedule-desktop.gnucash"), to: url)
        let store = try BookStore(url: url), ids = SystemIDGenerator(), assets = try #require(try await store.accounts().first { $0.name == "Assets" })
        let (bank, savings) = (assets.children[0].guid, assets.children[1].guid)
        let plan = try await store.createScheduledTransaction(ScheduledTransactionDraft(
            name: "Aside", start: "2027-01-05", end: .occurrences(2), recurrence: Recurrence(periodType: .month, start: "2027-01-05"),
            templateSplits: [.init(accountGuid: savings, value: try Money(num: 10, denom: 1)), .init(accountGuid: bank, value: try Money(num: -10, denom: 1))]), ids: ids)
        func text() throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }
        #expect(try text().contains("<act:name>\(plan.rawValue)</act:name>"))
        #expect(try await store.plannedEntries(from: "2027-01-01", to: "2027-12-31").filter { $0.plan == plan }.map(\.day) == ["2027-01-05", "2027-02-05"])
        _ = try await store.approveScheduledInstance(plan, date: "2027-01-05", ids: ids)
        #expect(try await store.scheduledTransaction(plan)?.remaining == 1)
        try await store.skipScheduledInstance(plan, date: "2027-02-05")
        #expect(try await store.plannedEntries(from: "2027-01-01", to: "2027-12-31").contains { $0.plan == plan } == false)
        await store.close()
    }
}
