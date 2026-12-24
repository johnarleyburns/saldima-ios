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

    @MainActor private final class Ended { var times = 0 }
    private let ended = Ended()

    /// The screen after a launch: the only memory is the files.
    private func screen() -> OverviewModel {
        let cache = SecureCache(
            files: files, cryptography: FakeCryptography(), clock: clock, key: Data(repeating: 1, count: 32))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return OverviewModel(
            tools: tools, cache: cache, clock: clock,
            when: WhenText(calendar: calendar, locale: Locale(identifier: "en_US")),
            onSignedOut: { [ended] in ended.times += 1 })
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
        #expect(model.totals?.netWorth == "$0.00")
        #expect(model.trouble == nil)
        #expect(model.staleness == nil)
        #expect(!model.isLoading)
    }

    @Test("sums up the main groups, and points at money nobody has placed")
    func groups() async throws {
        let sample = overview
        func book(_ imbalance: String) throws -> Overview {
            Overview(
                contractVersion: sample.contractVersion, book: sample.book, asOf: sample.asOf,
                generatedAt: sample.generatedAt, totals: sample.totals,
                summary: .init(
                    assets: try #require(Amount("1512.50")), liabilities: try #require(Amount("300.00")),
                    equity: try #require(Amount("500.00")), income: try #require(Amount("1000.00")),
                    expenses: try #require(Amount("1300.00")), netProfit: try #require(Amount("-300.00")),
                    imbalance: try #require(Amount(imbalance)),
                    incomeFrom: try #require(Day("2026-01-01"))),
                accounts: sample.accounts, bank: sample.bank, freshness: sample.freshness)
        }
        let (placed, loose) = (try book("0.00"), try book("-12.50"))
        tools.answer { _ in placed }
        let model = screen()
        await model.load()
        #expect(model.totals?.groups.map { "\($0.name) \($0.amount)" } == [
            "Assets $1,512.50", "Liabilities $300.00", "Equity $500.00", "Income $1,000.00",
            "Expenses $1,300.00", "Net profit \u{2212}$300.00", "Imbalance $0.00",
        ])
        #expect(model.totals?.groups.contains(where: \.needsFixing) == false)
        #expect(model.totals?.period == "Income, expenses and net profit since Jan 1, 2026.")
        tools.answer { _ in loose }
        await model.refresh()
        #expect(model.totals?.groups.last?.needsFixing == true)
        #expect(model.totals?.groups.last?.spoken == "Imbalance, minus $12.50, needs fixing")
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
        #expect(model.asOf?.replacingOccurrences(of: "\u{202F}", with: " ") == "Today, 8:00 AM")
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
        (ContractError.appTooOld(serverVersion: 2), .appTooOld),
        (ToolFailure(code: .subscriptionRequired, message: "Pay.", retryable: false), .subscriptionNeeded),
        (ToolFailure(code: .conflict, message: "Not now.", retryable: false), .refused("Not now.")),
    ])
    func troubles(error: any Error, expected: LoadTrouble) async {
        fail(with: error)
        let model = screen()
        await model.load()
        #expect(model.trouble == expected)
        #expect(ended.times == 0)
    }

    @Test("an ended sign-in is passed on, not shown here")
    func signedOut() async {
        fail(with: ClientError.signedOut)
        let model = screen()
        await model.load()
        #expect(ended.times == 1)
        #expect(model.trouble == nil)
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
