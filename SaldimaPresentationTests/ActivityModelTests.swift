// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

private func guid(_ number: Int) -> Guid {
    let digits = String(number)
    return Guid(String(repeating: "0", count: 32 - digits.count) + digits)!
}

private func entry(
    _ number: Int, _ day: String, _ name: String = "Shop", amount: String = "-10.00", after: String = "90.00",
    other: String? = "Supplies", receipt: Bool = false, voided: Bool = false
) -> AccountActivity.Entry {
    AccountActivity.Entry(
        transactionId: guid(1000 + number), splitId: guid(number), date: Day(day)!, description: name,
        amount: Amount(amount)!, runningBalance: Amount(after)!, reconcileState: .new,
        counterAccount: other.map { .init(id: guid(77), name: $0) }, hasReceipt: receipt, voided: voided)
}

private func page(
    _ entries: [AccountActivity.Entry], next: String? = nil, balance: String = "90.00", credit: Bool = false
) -> AccountActivity {
    AccountActivity(
        accountId: guid(5), currency: "USD", balance: Amount(balance)!, creditNormal: credit,
        entries: entries, nextCursor: next)
}

private func account(_ type: String = "BANK", total: String = "90.00") -> Overview.Account {
    Overview.Account(
        id: guid(5), name: "Checking", path: "Assets:Checking", type: type, currency: "USD",
        balance: Amount("90.00")!, total: Amount(total)!, creditNormal: type == "CREDIT",
        placeholder: false, hidden: false, bankLinked: false)
}

/// Holds an answer back until the test lets it go.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        arrivals.forEach { $0.resume() }
        arrivals = []
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func arrived() async {
        guard waiting.isEmpty else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

private let when: WhenText = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return WhenText(calendar: calendar, locale: Locale(identifier: "en_US"))
}()

@MainActor
@Suite("Account screen")
struct ActivityModelTests {
    @MainActor private final class Ended { var times = 0 }
    private let ended = Ended()
    private let clock = ManualClock(Instant("2026-12-24T18:00:00Z")!.date)
    private let files = FakeCacheFiles()
    private let tools = FakeTools { _ in page([entry(1, "2026-12-21")]) }

    private func screen(_ account: Overview.Account = account()) -> ActivityModel {
        let cache = SecureCache(
            files: files, cryptography: FakeCryptography(), clock: clock, key: Data(repeating: 1, count: 32))
        return ActivityModel(
            account: account, tools: tools, cache: cache, clock: clock, when: when,
            onSignedOut: { [ended] in ended.times += 1 })
    }

    private func answer(_ first: AccountActivity, then older: AccountActivity) {
        tools.answer { call in (call as? GetAccountActivity)?.cursor == nil ? first : older }
    }

    private func shown(_ model: ActivityModel) -> [String] {
        model.days.flatMap { day in
            [day.title] + day.rows.map { "  \($0.title) | \($0.detail) | \($0.amount)" }
        }
    }

    @Test("groups by day and says where the money went")
    func reads() async {
        answer(page([
            entry(1, "2026-12-21", "Harbor Office Supply", amount: "-84.17", receipt: true),
            entry(2, "2026-12-21", "Commission", amount: "2150.00", after: "174.17", other: "Commissions"),
            entry(3, "2025-12-31", "Payroll", other: nil),
            entry(4, "2025-12-30", "", amount: "0.00", voided: true),
        ]), then: page([]))
        let model = screen()
        #expect(model.balance == nil)
        await model.load()
        #expect(model.balance == "$90.00")
        #expect(!model.isWithoutSubaccounts)
        #expect(shown(model) == [
            "Mon, Dec 21",
            "  Harbor Office Supply | Supplies \u{B7} $90.00 | \u{2212}$84.17",
            "  Commission | Commissions \u{B7} $174.17 | +$2,150.00",
            "Wed, Dec 31, 2025", "  Payroll | Split \u{B7} $90.00 | \u{2212}$10.00",
            "Tue, Dec 30, 2025", "  No description | Voided \u{B7} $90.00 | $0.00",
        ])
        #expect(model.days.first?.rows.first?.spoken
            == "Harbor Office Supply, minus $84.17, Supplies \u{B7} $90.00, has a receipt")
    }

    @Test("a card reads the natural way round")
    func card() async {
        answer(page([entry(1, "2026-12-21", amount: "-20.00", after: "-20.00")], balance: "-20.00", credit: true),
               then: page([]))
        let model = screen(account("CREDIT", total: "-50.00"))
        await model.load()
        #expect(model.balance == "You owe $20.00")
        #expect(model.isWithoutSubaccounts)
        #expect(shown(model).last == "  Shop | Supplies \u{B7} $20.00 | +$20.00")
        answer(page([], balance: "7.00", credit: true), then: page([]))
        await model.refresh()
        #expect(model.balance == "$7.00 in your favor")
    }

    @Test("older pages follow, and nothing is listed twice")
    func older() async {
        answer(page([entry(1, "2026-12-21"), entry(2, "2026-12-20")], next: "a"),
               then: page([entry(2, "2026-12-20"), entry(3, "2026-12-20")]))
        let model = screen()
        await model.load()
        #expect(model.olderPage != nil)
        await model.loadOlder()
        #expect(model.activity?.entries.map(\.splitId) == [guid(1), guid(2), guid(3)])
        #expect(model.days.count == 2)
        #expect(model.olderPage == nil)
        #expect(!model.isLoadingOlder)
        let asked = tools.calls.count
        await model.loadOlder()
        #expect(tools.calls.count == asked)
    }

    @Test("an older page that fails can be asked for again")
    func olderFails() async {
        answer(page([entry(1, "2026-12-21")], next: "a"), then: page([]))
        let model = screen()
        await model.load()
        tools.answer { _ in throw ClientError.unreachable }
        await model.loadOlder()
        #expect(model.olderTrouble == .offline)
        #expect(model.trouble == nil)
        // Or the end of the list would ask forever.
        #expect(model.olderPage == nil)
        tools.answer { _ in page([entry(2, "2026-12-20")]) }
        await model.loadOlder()
        #expect(model.olderTrouble == nil)
        #expect(model.activity?.entries.count == 2)
    }

    @Test("an older page that arrives after a refresh is dropped")
    func olderLate() async throws {
        let gate = Gate()
        tools.answer { call in
            guard (call as? GetAccountActivity)?.cursor != nil else {
                return page([entry(1, "2026-12-21")], next: "a")
            }
            await gate.pass()
            return page([entry(9, "2026-12-01")])
        }
        let model = screen()
        await model.load()
        let before = try #require(model.olderPage)
        let late = Task { await model.loadOlder() }
        await gate.arrived()
        await model.refresh()
        #expect(model.olderPage != before)
        await gate.open()
        await late.value
        #expect(model.activity?.entries.map(\.splitId) == [guid(1)])
        await model.loadOlder()
        #expect(model.activity?.entries.count == 2)
    }

    @Test("coming back to the screen asks for nothing")
    func comesBack() async {
        let model = screen()
        await model.load()
        await model.load()
        #expect(tools.calls.count == 1)
    }

    @Test("offline, the last page stays, with its age")
    func offline() async throws {
        await screen().load()
        try clock.advance(by: 3600)
        tools.answer { _ in throw ClientError.unreachable }
        let model = screen()
        await model.load()
        #expect(model.days.count == 1)
        #expect(model.staleness?.replacingOccurrences(of: "\u{202F}", with: " ") == "Offline. From today, 6:00 PM.")
        // Next time it tries again.
        tools.answer { _ in page([entry(1, "2026-12-21"), entry(2, "2026-12-20")]) }
        await model.load()
        #expect(model.days.count == 2)
        #expect(model.staleness == nil)
    }

    @Test("an ended sign-in is passed on")
    func signedOut() async {
        tools.answer { _ in throw ClientError.signedOut }
        let model = screen()
        await model.load()
        #expect(ended.times == 1)
        #expect(model.trouble == nil)
    }
}

@MainActor
@Suite("Transaction screen")
struct TransactionModelTests {
    private let clock = ManualClock(Instant("2026-12-24T18:00:00Z")!.date)
    private let tools: FakeTools
    private let picture = Data([1, 2, 3])
    private nonisolated static let payroll = BookTransaction(
        guid: guid(1001), date: Day("2026-12-21")!, description: "Payroll", num: "1042", notes: "",
        voided: false, splits: [
            split(1, "Assets:Bank:Checking", "-3200.00", state: .reconciled),
            split(2, "Expenses:Wages", "2900.00", memo: "Dana"),
            split(3, "Expenses:Taxes", "300.00", memo: "Q4", state: .cleared),
        ])

    private nonisolated static func split(
        _ number: Int, _ path: String, _ amount: String, memo: String = "",
        state: AccountActivity.ReconcileState = .new
    ) -> BookTransaction.Split {
        .init(splitId: guid(number), accountGuid: guid(50 + number), accountPath: path, memo: memo,
              amount: Amount(amount)!, reconcileState: state)
    }

    init() {
        let picture = picture
        tools = FakeTools { call in
            guard let call = call as? GetReceipt else { return GetTransaction.Reply(transaction: Self.payroll) }
            return (GetReceipt.Reply(transactionId: call.transactionId, mimeType: "image/jpeg", sizeBytes: 3),
                    [ToolImage(data: picture, mimeType: "image/jpeg")])
        }
    }

    private func screen(receipt: Bool = true) async throws -> TransactionModel {
        let list = FakeTools { _ in
            page([entry(1, "2026-12-21", "Payroll", amount: "-3200.00", other: nil, receipt: receipt)])
        }
        let cache = SecureCache(
            files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: clock,
            key: Data(repeating: 1, count: 32))
        let activity = ActivityModel(
            account: account(), tools: list, cache: cache, clock: clock, when: when, onSignedOut: {})
        await activity.load()
        let row = try #require(activity.days.first?.rows.first)
        return TransactionModel(
            row.header(currency: "USD"), tools: tools, clock: clock, ids: SeededIDGenerator(start: 7), when: when,
            onSignedOut: {})
    }

    private func fail(_ name: String, with error: any Error) {
        let picture = picture
        tools.answer { call in
            if type(of: call).name == name { throw error }
            if call is GetTransaction { return GetTransaction.Reply(transaction: Self.payroll) }
            return (GetReceipt.Reply(transactionId: guid(1001), mimeType: "image/jpeg", sizeBytes: 3),
                    [ToolImage(data: picture, mimeType: "image/jpeg")])
        }
    }

    @Test("shows every part of a split, and the receipt")
    func whole() async throws {
        let model = try await screen()
        #expect(model.title == "Payroll")
        #expect(model.summary == "\u{2212}$3,200.00 \u{B7} Mon, Dec 21")
        #expect(model.receipt == .loading)
        await model.load()
        #expect(model.splits.map { "\($0.account) \($0.amount) \($0.note ?? "-")" } == [
            "Checking \u{2212}$3,200.00 Reconciled", "Wages $2,900.00 Dana", "Taxes $300.00 Q4 \u{B7} Cleared",
        ])
        #expect(model.splits.first?.spoken == "Checking, minus $3,200.00, Reconciled")
        #expect(model.extras.map { "\($0.label): \($0.value)" } == ["Number: 1042"])
        #expect(model.receipt == .shown(picture))
    }

    @Test("without a receipt, none is asked for")
    func noReceipt() async throws {
        let model = try await screen(receipt: false)
        await model.load()
        #expect(model.receipt == .none)
        #expect(tools.calls.count == 1)
    }

    @Test("a receipt that fails leaves the rest alone, and can be tried again")
    func receiptFails() async throws {
        fail(GetReceipt.name, with: ClientError.unreachable)
        let model = try await screen()
        await model.load()
        #expect(model.splits.count == 3)
        #expect(model.trouble == nil)
        #expect(model.receipt == .failed("The receipt needs a connection."))
        fail("none", with: ClientError.unreachable)
        await model.loadReceipt()
        #expect(model.receipt == .shown(picture))
    }

    @Test("a receipt that is no picture says where to open it")
    func notAPicture() async throws {
        tools.answer { call in
            call is GetTransaction
                ? GetTransaction.Reply(transaction: Self.payroll) as any Sendable
                : GetReceipt.Reply(transactionId: guid(1001), mimeType: "application/pdf", sizeBytes: 3)
        }
        let model = try await screen()
        await model.load()
        #expect(model.receipt == .failed("This receipt is not a picture. Open it on saldima.com."))
    }

    @Test("a new photo takes the place of the old one, and a second try is the same try")
    func attaches() async throws {
        let model = try await screen()
        await model.load()
        tools.answer { _ in throw ClientError.unreachable }
        await model.attach(Data([9]))
        #expect(model.attachProblem == "No connection. The photo is not saved yet.")
        #expect(model.receipt == .shown(picture))
        tools.answer { _ in AttachReceipt.Reply(transactionId: guid(1001), replaced: true) }
        await model.sendAgain()
        #expect(model.receipt == .shown(Data([9])))
        #expect(model.attachProblem == nil)
        let sent = tools.calls.compactMap { $0 as? AttachReceipt }
        #expect(sent.count == 2)
        #expect(Set(sent.map(\.idempotencyKey)).count == 1)
        #expect(sent.allSatisfy { $0.replace == true && $0.transactionId == guid(1001) })
    }

    @Test("a first photo replaces nothing")
    func attachesFirst() async throws {
        let model = try await screen(receipt: false)
        tools.answer { _ in AttachReceipt.Reply(transactionId: guid(1001), replaced: false) }
        await model.attach(Data([9]))
        #expect(model.receipt == .shown(Data([9])))
        #expect((tools.calls.last as? AttachReceipt)?.replace == nil)
    }

    @Test("details that fail can be tried again, without the receipt twice")
    func detailsFail() async throws {
        fail(GetTransaction.name, with: ClientError.unavailable(status: 503))
        let model = try await screen()
        await model.load()
        #expect(model.trouble == .serverBusy)
        #expect(model.receipt == .shown(picture))
        fail("none", with: ClientError.unreachable)
        await model.load()
        #expect(model.trouble == nil)
        #expect(model.splits.count == 3)
        #expect(tools.calls.filter { $0 is GetReceipt }.count == 1)
    }
}
