// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("Accounts screen")
struct OverviewModelTests {
    private let clock = ManualClock(Date(timeIntervalSince1970: 1_800_000_000))
    private let files = FakeCacheFiles()
    private let overview: Overview
    private let tools: FakeTools

    init() throws {
        let overview = try Contract.decoder().decode(
            Overview.self, from: ContractFixtures.reply("get_overview"))
        self.overview = overview
        tools = FakeTools { _ in overview }
    }


    /// The screen after a launch: the only memory is the files.
    private func screen() -> OverviewModel {
        let cache = SecureCache(
            files: files, cryptography: FakeCryptography(), clock: clock, key: Data(repeating: 1, count: 32))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return OverviewModel(
            tools: tools, cache: cache, clock: clock,
            when: WhenText(calendar: calendar, locale: Locale(identifier: "en_US")))
    }

    private func fail(with error: any Error) {
        tools.answer { _ in throw error }
    }

    @Test("shows the book")
    func fresh() async {
        let model = screen()
        #expect(model.totals == nil)
        await model.load()
        #expect(model.overview == overview)
        #expect(model.bookName == "Alder Lane Insurance")
        #expect(model.totals?.balance.total.amount == "$0.00")
        #expect(model.trouble == nil)
        #expect(model.staleness == nil)
        #expect(!model.isLoading)
    }

    @Test("is a short balance sheet and income statement, and points at money nobody has placed")
    func groups() async throws {
        let sample = overview
        func account(_ number: Int, _ name: String, _ balance: String) throws -> Overview.Account {
            let balance = try #require(Amount(balance))
            return Overview.Account(
                id: try #require(Guid("\(number)" + String(repeating: "0", count: 29))), parentId: nil, name: name, path: name, type: "BANK", currency: "USD",
                balance: balance, total: balance, creditNormal: false, placeholder: false, hidden: false,
                bankLinked: false)
        }
        func book(_ imbalance: String) throws -> Overview {
            Overview(
                contractVersion: sample.contractVersion, book: sample.book, asOf: sample.asOf,
                generatedAt: sample.generatedAt,
                totals: .init(
                    assets: try #require(Amount("1500.00")), liabilities: try #require(Amount("300.00")),
                    netWorth: try #require(Amount("1200.00")), complete: true),
                summary: .init(
                    assets: try #require(Amount("1512.50")), liabilities: try #require(Amount("300.00")),
                    equity: try #require(Amount("500.00")), income: try #require(Amount("1000.00")),
                    expenses: try #require(Amount("1300.00")), netProfit: try #require(Amount("-300.00")),
                    imbalance: try #require(Amount(imbalance)),
                    incomeFrom: try #require(Day("2026-01-01"))),
                accounts: sample.accounts + [
                    try account(901, "Imbalance-USD", imbalance), try account(902, "Orphan-USD", "0.00"),
                    try account(903, "Imbalance reserve", "5.00"),
                ], bank: sample.bank, freshness: sample.freshness)
        }
        let (placed, loose) = (try book("0.00"), try book("-12.50"))
        tools.answer { _ in placed }
        let model = screen()
        await model.load()
        let totals = try #require(model.totals)
        #expect(totals.balance.lines.map(\.spoken) == ["Assets, $1,500.00", "Liabilities, $300.00"])
        #expect(totals.balance.total.spoken == "Net worth, $1,200.00")
        #expect(totals.income.period == "Jan 1, 2026 to today")
        #expect(totals.income.lines.map(\.spoken) == ["Income, $1,000.00", "Expenses, $1,300.00"])
        #expect(totals.income.total.spoken == "Net profit, minus $300.00")
        #expect(totals.unplaced.isEmpty)
        tools.answer { _ in loose }
        await model.refresh()
        #expect(model.totals?.unplaced.map(\.line.spoken) == ["Imbalance-USD, minus $12.50"])
        // Tapping it opens that account.
        #expect(model.totals?.unplaced.first.flatMap { model.account($0.id) }?.name == "Imbalance-USD")
    }

    @Test("opens and closes the whole tree, and starts afresh in another book")
    func wholeTree() async throws {
        let model = screen()
        await model.load()
        let start = model.tree.rows
        #expect(start.contains { $0.branch == .open })
        model.closeAll()
        #expect(!model.tree.rows.isEmpty)
        #expect(model.tree.rows.allSatisfy { $0.depth == 0 && $0.branch != .open })
        model.openAll()
        #expect(model.tree.rows.allSatisfy { $0.branch != .closed })
        let branch = try #require(model.tree.branches.first)
        model.turn(branch)
        #expect(model.tree.rows.first { $0.id == branch }?.branch == .closed)
        await model.startOver()
        #expect(model.tree.rows == start)
    }

    @Test("offline, the last numbers stay, with their age")
    func offline() async throws {
        await screen().load()
        try clock.advance(by: 3600)
        fail(with: ClientError.unreachable)
        let model = screen()
        await model.load()
        #expect(model.overview == overview)
        #expect(model.trouble == .offline)
        // The download an hour ago, not this try.
        #expect(model.update?.book.replacingOccurrences(of: "\u{202F}", with: " ") == "Updated today, 8:00 AM")
        #expect(model.totals?.balance.period == "Jan 15, 2026")
        #expect(model.dates.first?.label == "As of")
        #expect(model.dates.first?.value.replacingOccurrences(of: "\u{202F}", with: " ") == "Today, 8:00 AM")
        let line = try #require(model.staleness).replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(line == "Offline. Balances from today, 8:00 AM.")
    }

    @Test("offline the very first time, it says so and shows no zeros")
    func offlineFirst() async {
        fail(with: ClientError.unreachable)
        let model = screen()
        await model.load()
        #expect(model.overview == nil)
        #expect(model.totals == nil)
        #expect(model.tree.rows.isEmpty)
        #expect(model.trouble == .offline)
        #expect(model.staleness == nil)
    }

    @Test("a damaged copy is as if there were none")
    func damaged() async {
        await screen().load()
        await files.replaceAll(with: Data("junk".utf8))
        fail(with: ClientError.unreachable)
        let model = screen()
        await model.load()
        #expect(model.overview == nil)
        #expect(model.trouble == .offline)
    }

    @Test("trouble goes away once it works again")
    func recovers() async {
        fail(with: ClientError.unavailable(status: 503))
        let model = screen()
        await model.load()
        #expect(model.trouble == .serverBusy)
        tools.answer { [overview] _ in overview }
        await model.refresh()
        #expect(model.trouble == nil)
        #expect(model.overview == overview)
    }

    @Test("each failure is something a person can act on", arguments: [
        (ClientError.unavailable(status: 503) as any Error, LoadTrouble.serverBusy),
        (ClientError.badReply, .unexpected),
        (ToolFailure(code: .conflict, message: "Not now.", retryable: false), .refused("Not now.")),
    ])
    func troubles(error: any Error, expected: LoadTrouble) async {
        fail(with: error)
        let model = screen()
        await model.load()
        #expect(model.trouble == expected)
    }

    @Test("asking twice at once asks the server once")
    func together() async {
        let model = screen()
        async let first: Void = model.refresh()
        async let second: Void = model.refresh()
        _ = await (first, second)
        #expect(tools.calls.count == 1)
        await model.refresh()
        #expect(tools.calls.count == 2)
    }
}
