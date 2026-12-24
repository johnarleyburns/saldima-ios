// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

private func guid(_ number: Int) -> Guid {
    let digits = String(number)
    return Guid(String(repeating: "0", count: 32 - digits.count) + digits)!
}

private let visa = guid(1)
private let supplies = guid(2)
private let meals = guid(3)

private func account(_ id: Guid, _ path: String, _ type: String) -> Overview.Account {
    Overview.Account(
        id: id, name: String(path.split(separator: ":").last!), path: path, type: type, currency: "USD",
        balance: Amount("0.00")!, total: Amount("0.00")!, creditNormal: false, placeholder: false,
        hidden: false, bankLinked: false)
}

/// Saves receipts the way the real server does: a key that was seen gets the
/// first answer again.
private final class Till: Sendable {
    struct State {
        var book = "agency"
        var posted: [String: CreateReceipt] = [:]
        var attached: [String: Guid] = [:]
        var matches: [CreateReceipt.Reply.PossibleMatch] = []
        /// Saves it, and then the answer is lost.
        var losesAnswers = false
        var refusal: ToolFailure?
        var found: [SearchTransactions.Found] = []
    }

    let state = Mutex(State())
    let sample: Overview

    init(_ sample: Overview) { self.sample = sample }

    func set(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }
    var posted: [CreateReceipt] { state.withLock { Array($0.posted.values) } }
    var attached: [Guid] { state.withLock { Array($0.attached.values) } }

    func answer(_ call: any ToolCall) throws -> any Sendable {
        try state.withLock { state in
            switch call {
            case is GetOverview:
                return Overview(
                    contractVersion: 1, book: .init(id: state.book, name: state.book, currency: "USD"),
                    asOf: sample.asOf, generatedAt: sample.generatedAt, totals: sample.totals,
                    summary: sample.summary,
                    accounts: [
                        account(visa, "Liabilities:Visa", "CREDIT"),
                        account(supplies, "Expenses:Office Supplies", "EXPENSE"),
                        account(meals, "Expenses:Meals", "EXPENSE"),
                    ],
                    bank: sample.bank, freshness: sample.freshness)
            case is SearchTransactions:
                return SearchTransactions.Reply(transactions: state.found)
            case let call as CreateReceipt:
                if let refusal = state.refusal { throw refusal }
                if call.dryRun == true {
                    return CreateReceipt.Reply(possibleMatches: state.matches, dryRun: true)
                }
                if state.posted[call.idempotencyKey] == nil { state.posted[call.idempotencyKey] = call }
                if state.losesAnswers { throw ClientError.unreachable }
                return CreateReceipt.Reply(transactionId: guid(500), possibleMatches: [], dryRun: false)
            case let call as AttachReceipt:
                state.attached[call.idempotencyKey] = call.transactionId
                if state.losesAnswers { throw ClientError.unreachable }
                return AttachReceipt.Reply(transactionId: call.transactionId, replaced: false)
            default:
                throw ClientError.badReply
            }
        }
    }
}

@MainActor
@Suite("Receipts")
struct ReceiptsModelTests {
    private let clock = ManualClock(Instant("2026-12-24T18:00:00Z")!.date)
    private let files = FakeCacheFiles()
    private let ids = SeededIDGenerator(start: 1)
    private let till: Till
    private let tools: FakeTools
    private let photo = Data([1, 2, 3])
    private let lines = ["HARBOR OFFICE SUPPLY", "12/22/2026", "TOTAL 31.08"]

    init() throws {
        let sample = try Contract.decoder().decode(Overview.self, from: ContractFixtures.reply("get_overview"))
        let till = Till(sample)
        self.till = till
        tools = FakeTools { try till.answer($0) }
    }

    /// The tab after a launch: the only memory is the files.
    private func tab() async -> ReceiptsModel {
        let cache = SecureCache(
            files: files, cryptography: FakeCryptography(), clock: clock, key: Data(repeating: 1, count: 32))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let when = WhenText(calendar: calendar, locale: Locale(identifier: "en_US"))
        let overview = OverviewModel(tools: tools, cache: cache, clock: clock, when: when, onSignedOut: {})
        await overview.refresh()
        let model = ReceiptsModel(
            tools: tools, overview: overview, cache: cache, clock: clock, ids: ids, when: when, onSignedOut: {})
        await model.load()
        return model
    }

    /// One that is ready to save.
    private func ready(_ tab: ReceiptsModel) async throws -> NewReceiptModel {
        let receipt = try #require(await tab.start(photo, lines: lines))
        receipt.category = supplies
        receipt.paidFrom = visa
        #expect(receipt.canSave)
        return receipt
    }

    @Test("lists what has a photo by month, with the server's own amounts")
    func list() async {
        func found(_ number: Int, _ day: String, link: String?, _ splits: [(String, String)])
            -> SearchTransactions.Found {
            .init(guid: guid(number), date: Day(day)!, description: "Shop \(number)", num: "", notes: "",
                  docLink: link, voided: false, splits: splits.map {
                      .init(accountGuid: guid(9), accountPath: $0.0, memo: "", amount: Amount($0.1)!, reconcileState: .new)
                  })
        }
        till.set {
            $0.found = [
                found(1, "2026-12-21", link: "receipts/a.jpg", [("L:Visa", "-84.17"), ("E:Office Supplies", "84.17")]),
                found(2, "2026-12-10", link: "https://example.com/x.pdf", [("L:Visa", "-1.00"), ("E:Meals", "1.00")]),
                found(3, "2026-12-09", link: "receipts/b.jpg", [("L:Visa", "-9.00"), ("E:Meals", "5.00"), ("E:Tips", "4.00")]),
                found(4, "2025-11-24", link: "receipts/c.jpg", [("L:Visa", "-145.00"), ("E:Printing", "145.00")]),
            ]
        }
        let model = await tab()
        #expect(model.months.map(\.title) == ["December 2026", "November 2025"])
        #expect(model.months.flatMap(\.rows).map { "\($0.header.title) | \($0.detail) | \($0.header.amount)" } == [
            "Shop 1 | Dec 21 \u{B7} Office Supplies | $84.17",
            "Shop 3 | Dec 9 \u{B7} Split | $9.00",
            "Shop 4 | Nov 24, 2025 \u{B7} Printing | $145.00",
        ])
        #expect(!model.isCut)
    }

    @Test("fills in what it could read, and nothing else")
    func reads() async throws {
        let receipt = try #require(await tab().start(photo, lines: lines))
        #expect(receipt.amount == "31.08")
        #expect(receipt.shop == "Harbor Office Supply")
        #expect(receipt.date == Day("2026-12-22"))
        #expect(receipt.wasRead)
        #expect(receipt.categoryName == nil)
        #expect(!receipt.canSave)
        // A better photo changes what was read, not what was typed.
        receipt.shop = "Harbor"
        await receipt.take(photo, lines: ["HARBOR OFFICE", "TOTAL 31.98"])
        #expect(receipt.amount == "31.98")
        #expect(receipt.shop == "Harbor")
        #expect(receipt.date == Day("2026-12-22"))
    }

    @Test("saves it once, and starts from the same accounts next time")
    func saves() async throws {
        let tab = await tab()
        let receipt = try await ready(tab)
        await receipt.save()
        #expect(receipt.step == .saved)
        let post = try #require(till.posted.first)
        #expect(till.posted.count == 1)
        #expect(post.description == "Harbor Office Supply")
        #expect(post.amount == Amount("31.08"))
        #expect(post.expenseAccountId == supplies)
        #expect(post.paymentAccountId == visa)
        #expect(post.image == ReceiptImage(photo, mimeType: .jpeg))
        #expect(tab.unfinished == nil)
        #expect(await self.tab().unfinished == nil)

        let next = try #require(await tab.start(photo, lines: lines))
        #expect(next.categoryName == "Office Supplies")
        #expect(next.paidFromName == "Visa")
        await next.save()
        #expect(till.posted.count == 2)
    }

    @Test("asks when the purchase may be there already, and attaching posts nothing")
    func attaches() async throws {
        till.set {
            $0.matches = [.init(
                transactionId: guid(700), date: Day("2026-12-22")!, description: "HARBOR OFFICE SUPPLY",
                amount: Amount("-31.08")!, hasReceipt: false)]
        }
        let receipt = try await ready(await tab())
        await receipt.save()
        #expect(receipt.step == .asking([.init(
            id: guid(700), title: "HARBOR OFFICE SUPPLY", detail: "Dec 22 \u{B7} Visa",
            amount: "\u{2212}$31.08", hasReceipt: false)]))
        await receipt.attach(to: guid(700))
        #expect(receipt.step == .saved)
        #expect(till.attached == [guid(700)])
        #expect(till.posted.isEmpty)
    }

    @Test("records it when it is another purchase after all")
    func separately() async throws {
        till.set {
            $0.matches = [.init(
                transactionId: guid(700), date: Day("2026-12-22")!, description: "Other",
                amount: Amount("-31.08")!, hasReceipt: true)]
        }
        let receipt = try await ready(await tab())
        await receipt.save()
        receipt.goBack()
        #expect(receipt.step == .editing)
        await receipt.save()
        await receipt.recordSeparately()
        #expect(till.posted.count == 1)
        #expect(till.attached.isEmpty)
    }

    @Test("a lost answer posts once, even after the app was closed")
    func lostAnswer() async throws {
        till.set { $0.losesAnswers = true }
        let receipt = try await ready(await tab())
        await receipt.save()
        #expect(receipt.step == .editing)
        #expect(receipt.isUnsure)
        #expect(receipt.problem?.contains("not be saved twice") == true)
        till.set { $0.losesAnswers = false }
        let after = try #require(await tab().unfinished)
        #expect(after.isUnsure)
        #expect(after.shop == "Harbor Office Supply")
        await after.save()
        #expect(after.step == .saved)
        #expect(till.posted.count == 1)
        // Asking whether it is there already would have found the thing itself.
        #expect(tools.calls.filter { ($0 as? CreateReceipt)?.dryRun == true }.count == 1)
    }

    @Test("a day later the server has forgotten the key, so it looks first")
    func oldRetry() async throws {
        till.set { $0.losesAnswers = true }
        let receipt = try await ready(await tab())
        await receipt.save()
        try clock.advance(by: 25 * 3600)
        till.set {
            $0.losesAnswers = false
            $0.matches = [.init(
                transactionId: guid(500), date: Day("2026-12-22")!, description: "Harbor Office Supply",
                amount: Amount("-31.08")!, hasReceipt: true)]
        }
        await receipt.save()
        guard case .asking = receipt.step else {
            Issue.record("did not ask")
            return
        }
        #expect(till.posted.count == 1)
    }

    @Test("a refusal says why, and can be put right")
    func refused() async throws {
        till.set { $0.refusal = ToolFailure(code: .notFound, message: "That account is gone.", retryable: false) }
        let receipt = try await ready(await tab())
        await receipt.save()
        #expect(receipt.problem == "That account is gone.")
        #expect(!receipt.isUnsure)
        till.set { $0.refusal = nil }
        receipt.category = meals
        await receipt.save()
        #expect(till.posted.map(\.expenseAccountId) == [meals])
    }

    @Test("what was typed is still there after the app was closed, in its own book")
    func draft() async throws {
        let receipt = try #require(await tab().start(photo, lines: []))
        #expect(!receipt.wasRead)
        receipt.amount = "12.50"
        receipt.category = meals
        await receipt.finishWriting()
        let after = try #require(await tab().unfinished)
        #expect(after.amount == "12.50")
        #expect(after.categoryName == "Meals")
        #expect(after.photo == photo)
        till.set { $0.book = "rentals" }
        #expect(await tab().unfinished == nil)
        till.set { $0.book = "agency" }
        let back = await tab()
        await back.discardUnfinished()
        #expect(back.unfinished == nil)
        #expect(await tab().unfinished == nil)
    }

    @Test("understands an amount the way people type it", arguments: [
        ("31.08", "31.08"), ("$1,234.50", "1234.50"), ("31,08", "31.08"), ("1,234", "1234"), ("12", "12"),
        ("12.", "12"), ("12.5", "12.5"), ("", nil), ("0.00", nil), ("-5", nil), ("1.234", nil), ("abc", nil),
    ] as [(String, String?)])
    func amounts(text: String, expected: String?) {
        #expect(NewReceiptModel.amount(from: text)?.rawValue == expected)
    }

    @Test("offers what a receipt can be for, and what can pay for it")
    func accounts() async throws {
        let book = try #require(try await Self.book(tools))
        #expect(CategoryList.spending(book).sections.map(\.title) == ["Expenses"])
        #expect(CategoryList.paying(book).sections.flatMap(\.rows).map(\.name) == ["Visa"])
    }

    private static func book(_ tools: FakeTools) async throws -> Overview? { try await tools.call(GetOverview()) }
}
