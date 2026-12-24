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
        #expect(model.accounts.sections.isEmpty)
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
