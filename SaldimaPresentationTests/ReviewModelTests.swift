// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

private func guid(_ number: Int) -> Guid {
    let digits = String(number)
    return Guid(String(repeating: "0", count: 32 - digits.count) + digits)!
}

private let checking = guid(1)
private let fuel = guid(2)
private let sales = guid(3)
private let savings = guid(4)

private func account(
    _ id: Guid, _ path: String, _ type: String, currency: String = "USD", hidden: Bool = false,
    group: Bool = false
) -> Overview.Account {
    Overview.Account(
        id: id, name: String(path.split(separator: ":").last!), path: path, type: type, currency: currency,
        balance: Amount("0.00")!, total: Amount("0.00")!, creditNormal: false, placeholder: group,
        hidden: hidden, bankLinked: false)
}

private let accounts = [
    account(guid(10), "Assets", "ASSET", group: true),
    account(checking, "Assets:Checking", "BANK"),
    account(savings, "Assets:Savings", "BANK"),
    account(guid(11), "Assets:Euros", "BANK", currency: "EUR"),
    account(guid(12), "Expenses", "EXPENSE", group: true),
    account(guid(13), "Expenses:Auto", "EXPENSE"),
    account(fuel, "Expenses:Auto:Fuel", "EXPENSE"),
    account(guid(14), "Expenses:Old", "EXPENSE", hidden: true),
    account(sales, "Income:Sales", "INCOME"),
]

private func item(
    _ number: Int, _ amount: String = "-46.20", suggested: Guid? = nil, matches: Bool = false,
    on day: String = "2026-12-22"
) -> PendingBankTransaction {
    PendingBankTransaction(
        id: guid(100 + number), linkId: guid(50), accountId: checking, date: Day(day)!,
        amount: Amount(amount)!, description: "SHOP \(number)", memo: "",
        suggestion: suggested.map { .init(accountId: $0, source: .history) },
        possibleMatch: matches
            ? .init(transactionId: guid(900 + number), date: Day("2026-12-21")!, description: "Shop", hasReceipt: true)
            : nil)
}

/// A server with one queue, that records decisions the way the real one does.
private final class Bank: Sendable {
    struct State {
        var book = "agency"
        var pending: [PendingBankTransaction]
        var skipped: [PendingBankTransaction] = []
        var tied: Set<Guid> = []
        var refuses: ToolFailure?
        var pageSize = 50
        var sync = SyncBankLinks.Reply(results: [], pending: 0)
    }

    let state: Mutex<State>
    let sample: Overview

    init(_ sample: Overview, _ pending: [PendingBankTransaction]) {
        self.sample = sample
        state = Mutex(State(pending: pending))
    }

    func set(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    func answer(_ call: any ToolCall) throws -> any Sendable {
        try state.withLock { state in
            switch call {
            case is GetOverview:
                return Overview(
                    contractVersion: 1, book: .init(id: state.book, name: state.book, currency: "USD"),
                    asOf: sample.asOf, generatedAt: sample.generatedAt, totals: sample.totals,
                    summary: sample.summary, accounts: accounts,
                    bank: .init(links: 1, pending: state.pending.count), freshness: sample.freshness)
            case let call as ListPendingBankTransactions:
                let all = call.status == .skipped ? state.skipped : state.pending
                let start = call.cursor.flatMap { Int($0) } ?? 0
                let end = min(all.count, start + state.pageSize)
                return ListPendingBankTransactions.Reply(
                    items: Array(all[min(start, end)..<end]), total: all.count,
                    nextCursor: end < all.count ? String(end) : nil)
            case let call as CommitPendingBankTransactions:
                if let error = state.refuses { throw error }
                let ties = call.items.compactMap(\.transactionId)
                // Like the real one, which then records none of them.
                if Set(ties).count != ties.count || !state.tied.isDisjoint(with: ties) {
                    throw ToolFailure(code: .conflict, message: "Tied already.", retryable: false)
                }
                state.tied.formUnion(ties)
                for each in call.items {
                    if each.action == .restore {
                        state.pending += state.skipped.filter { $0.id == each.id }
                        state.skipped.removeAll { $0.id == each.id }
                    } else {
                        if each.action == .skip { state.skipped += state.pending.filter { $0.id == each.id } }
                        state.pending.removeAll { $0.id == each.id }
                    }
                }
                return CommitPendingBankTransactions.Reply(
                    results: call.items.map { .init(id: $0.id, status: .imported) },
                    pending: state.pending.count, dryRun: false)
            case is SyncBankLinks:
                return state.sync
            case is ListBankLinks:
                return ListBankLinks.Reply(links: [
                    .init(id: guid(50), bankAccountName: "x", accountId: checking, accountName: "Checking", pending: 0),
                ])
            default:
                throw ClientError.badReply
            }
        }
    }
}

@MainActor
private struct Desk {
    let server: Bank
    let tools: FakeTools
    let overview: OverviewModel
    let review: ReviewModel
    let bank: BankModel

    init(_ pending: [PendingBankTransaction]) async throws {
        let sample = try Contract.decoder().decode(Overview.self, from: ContractFixtures.reply("get_overview"))
        let server = Bank(sample, pending)
        let tools = FakeTools { try server.answer($0) }
        let clock = ManualClock(Instant("2026-12-24T18:00:00Z")!.date)
        let cache = SecureCache(
            files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: clock,
            key: Data(repeating: 1, count: 32))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let when = WhenText(calendar: calendar, locale: Locale(identifier: "en_US"))
        let overview = OverviewModel(tools: tools, cache: cache, clock: clock, when: when, onSignedOut: {})
        let review = ReviewModel(tools: tools, overview: overview, clock: clock, when: when, onSignedOut: {})
        self.server = server
        self.tools = tools
        self.overview = overview
        self.review = review
        bank = BankModel(tools: tools, overview: overview, review: review, clock: clock, when: when, onSignedOut: {})
        await overview.load()
        await review.load()
    }

    /// Finds matches the way the server does: the nearest in the book that no
    /// other bank transaction has.
    func hasBook(_ days: [String]) {
        let server = server
        tools.answer { call in
            guard let list = call as? ListPendingBankTransactions, list.status == .pending,
                  let page = try server.answer(call) as? ListPendingBankTransactions.Reply
            else { return try server.answer(call) }
            let taken = server.state.withLock { $0.tied }
            let items = page.items.map { item in
                let free = days.indices.filter { !taken.contains(guid(900 + $0)) && item.date.days(to: Day(days[$0])!) <= 3 }
                let best = free.min { item.date.days(to: Day(days[$0])!) < item.date.days(to: Day(days[$1])!) }
                return PendingBankTransaction(
                    id: item.id, linkId: item.linkId, accountId: item.accountId, date: item.date,
                    amount: item.amount, description: item.description, memo: "",
                    possibleMatch: best.map {
                        .init(transactionId: guid(900 + $0), date: Day(days[$0])!, description: "In the book", hasReceipt: false)
                    })
            }
            return ListPendingBankTransactions.Reply(items: items, total: page.total, nextCursor: page.nextCursor)
        }
    }

    var commits: [[CommitPendingBankTransactions.Item]] {
        tools.calls.compactMap { ($0 as? CommitPendingBankTransactions)?.items }
    }

    var names: [String] { review.rows.map(\.title) }
}

@MainActor
@Suite("Review")
struct ReviewModelTests {
    @Test("says what each one is and what can be done with it")
    func reads() async throws {
        let desk = try await Desk([item(1, suggested: fuel), item(2, "-84.17", matches: true), item(3, "212.50")])
        #expect(desk.review.rows.map(\.choice) == [
            .category("Fuel"), .match("Looks like Shop, Dec 21, already in your book with a receipt."), .undecided,
        ])
        #expect(desk.review.rows.map(\.amount) == ["\u{2212}$46.20", "\u{2212}$84.17", "+$212.50"])
        #expect(desk.review.rows.first?.detail == "Dec 22 \u{B7} Checking")
        #expect(desk.review.rows.first?.spoken == "SHOP 1, minus $46.20, Dec 22 \u{B7} Checking")
        #expect(desk.review.pending == 3)
    }

    @Test("a suggestion that is gone from the book is not offered")
    func goneSuggestion() async throws {
        let desk = try await Desk([item(1, suggested: guid(999))])
        #expect(desk.review.rows.map(\.choice) == [.undecided])
        await desk.review.confirm(guid(101))
        #expect(desk.commits.isEmpty)
    }

    @Test("confirming records it, takes it away, and brings the balances up to date")
    func confirms() async throws {
        let desk = try await Desk([item(1, suggested: fuel), item(2)])
        await desk.review.confirm(guid(101))
        #expect(desk.commits == [[.import(guid(101), to: fuel)]])
        #expect(desk.names == ["SHOP 2"])
        #expect(desk.review.pending == 1)
        #expect(desk.tools.calls.filter { $0 is GetOverview }.count == 2)
    }

    @Test("a chosen category wins over the suggestion")
    func chooses() async throws {
        let desk = try await Desk([item(1, suggested: fuel)])
        desk.review.choose(savings, for: guid(101))
        #expect(desk.review.rows.map(\.choice) == [.category("Savings")])
        await desk.review.confirm(guid(101))
        #expect(desk.commits == [[.import(guid(101), to: savings)]])
    }

    @Test("confirming all leaves out whatever may already be in the book")
    func confirmsAll() async throws {
        let desk = try await Desk([
            item(1, suggested: fuel), item(2, suggested: fuel, matches: true), item(3), item(4, suggested: fuel),
        ])
        #expect(desk.review.ready.count == 2)
        await desk.review.confirmReady()
        #expect(desk.commits == [[.import(guid(101), to: fuel), .import(guid(104), to: fuel)]])
        #expect(desk.names == ["SHOP 2", "SHOP 3"])
        // Once a person has said that it is another purchase, it counts too.
        desk.review.isNotTheSame(guid(102))
        #expect(desk.review.ready.map(\.id) == [guid(102)])
    }

    @Test("matches the whole queue, not only the page on the screen")
    func matchesAll() async throws {
        let desk = try await Desk([])
        let days = (0..<5).map { "2026-12-\(10 + $0 * 4)" }
        desk.server.set { $0.pending = days.enumerated().map { item($0.offset, on: $0.element) } + [item(8, on: "2026-10-01")]; $0.pageSize = 2 }
        desk.hasBook(days)
        await desk.review.load()
        #expect(desk.review.matchable == 2)
        await desk.review.matchAll()
        #expect(desk.names == ["SHOP 8"])
        #expect(desk.review.pending == 1)
        #expect(desk.review.matchedAll == "Matched 5 to your book.")
        #expect(desk.commits.flatMap { $0 }.allSatisfy { $0.action == .match })
        #expect(!desk.review.isMatchingAll)
    }

    @Test("one in the book is never used for two at the bank")
    func matchesOneEach() async throws {
        let desk = try await Desk([])
        // Three at the bank for two in the book, and all point at the same one first.
        desk.server.set { $0.pending = [item(1, on: "2026-12-12"), item(2, on: "2026-12-10"), item(3, on: "2026-12-10")] }
        desk.hasBook(["2026-12-10", "2026-12-08"])
        await desk.review.load()
        #expect(desk.review.matchable == 3)
        await desk.review.matchAll()
        #expect(desk.commits == [[.match(guid(102), with: guid(900))], [.match(guid(103), with: guid(901))]])
        #expect(desk.names == ["SHOP 1"])
        #expect(desk.review.rows.first?.choice == .undecided)
        #expect(desk.review.problem == nil)
    }

    @Test("leaves alone what a person said is not the same, and stops when it is not recorded")
    func matchesAllButThose() async throws {
        let desk = try await Desk([])
        desk.server.set { $0.pending = [item(1, on: "2026-12-12"), item(2, on: "2026-12-20")] }
        desk.hasBook(["2026-12-12", "2026-12-20"])
        await desk.review.load()
        desk.review.isNotTheSame(guid(101))
        desk.server.set { $0.refuses = ToolFailure(code: .conflict, message: "Try again in a moment.", retryable: true) }
        await desk.review.matchAll()
        #expect(desk.names == ["SHOP 1", "SHOP 2"])
        #expect(desk.review.problem == "Try again in a moment.")
        #expect(desk.review.matchedAll == nil)
        desk.server.set { $0.refuses = nil }
        await desk.review.matchAll()
        #expect(desk.names == ["SHOP 1"])
        #expect(desk.review.matchedAll == "Matched 1 to your book.")
    }

    @Test("matching ties it to what is there")
    func matches() async throws {
        let desk = try await Desk([item(1, suggested: fuel, matches: true)])
        await desk.review.match(guid(101))
        #expect(desk.commits == [[.match(guid(101), with: guid(901))]])
        #expect(desk.review.rows.isEmpty)
    }

    @Test("a decision that was not recorded puts every row back where it was")
    func failure() async throws {
        let desk = try await Desk([item(1, suggested: fuel), item(2), item(3, suggested: fuel)])
        let before = desk.review.rows
        desk.server.set { $0.refuses = ToolFailure(code: .conflict, message: "Already matched.", retryable: false) }
        await desk.review.confirmReady()
        #expect(desk.review.rows == before)
        #expect(desk.review.pending == 3)
        #expect(desk.review.problem == "Already matched.")
        desk.server.set { $0.refuses = nil }
        await desk.review.confirmReady()
        #expect(desk.names == ["SHOP 2"])
        #expect(desk.review.problem == nil)
    }

    @Test("a skip can be undone at once, or later from the list")
    func skips() async throws {
        let desk = try await Desk([item(1), item(2)])
        await desk.review.skip(guid(101))
        #expect(desk.names == ["SHOP 2"])
        #expect(desk.review.lastSkipped?.id == guid(101))
        await desk.review.undoSkip()
        #expect(desk.review.lastSkipped == nil)
        #expect(Set(desk.names) == ["SHOP 1", "SHOP 2"])
        await desk.review.skip(guid(102))
        await desk.review.loadSkipped()
        #expect(desk.review.isSkippedKnown)
        #expect(desk.review.skippedRows.isEmpty == false)
        await desk.review.restore(guid(102))
        #expect(desk.review.skippedRows.isEmpty)
        #expect(Set(desk.names) == ["SHOP 1", "SHOP 2"])
        #expect(desk.review.pending == 2)
    }

    @Test("a long queue comes page by page, and the badge counts all of it")
    func pages() async throws {
        let desk = try await Desk([item(1)])
        desk.server.set { $0.pending = (1...5).map { item($0) }; $0.pageSize = 2 }
        await desk.review.load()
        #expect(desk.names == ["SHOP 1", "SHOP 2"])
        #expect(desk.review.pending == 5)
        await desk.review.loadMore()
        await desk.review.loadMore()
        #expect(desk.names.count == 5)
        #expect(!desk.review.hasMore)
    }

    @Test("nothing of one book shows in another")
    func otherBook() async throws {
        let desk = try await Desk([item(1, suggested: fuel)])
        desk.server.set { $0.book = "rentals"; $0.pending = [item(2), item(3)] }
        await desk.overview.startOver()
        #expect(desk.review.rows.isEmpty)
        #expect(!desk.review.isKnown)
        #expect(desk.review.pending == 2)
        await desk.review.load()
        #expect(desk.names == ["SHOP 2", "SHOP 3"])
    }
}

@MainActor
@Suite("Bank refresh")
struct BankModelTests {
    private func result(_ status: SyncBankLinks.Reply.Status, new: Int = 0, message: String? = nil, link: Int = 50)
        -> SyncBankLinks.Reply.Result {
        .init(linkId: guid(link), status: status, new: new, message: message)
    }

    @Test("brings in what is new")
    func new() async throws {
        let desk = try await Desk([])
        desk.server.set {
            $0.sync = .init(results: [result(.synced, new: 2), result(.skippedRecent, link: 51)], pending: 2)
            $0.pending = [item(1), item(2)]
        }
        await desk.bank.refresh()
        #expect(desk.bank.outcome == ["2 new transactions"])
        #expect(!desk.bank.hasFailures)
        #expect(desk.names.count == 2)
        #expect(desk.overview.overview?.bank.pending == 2)
    }

    @Test("one bank that fails does not hide what the other one brought")
    func partial() async throws {
        let desk = try await Desk([])
        desk.server.set {
            $0.sync = .init(
                results: [result(.failed, message: "Sign in to your bank again."), result(.synced, new: 1, link: 51)],
                pending: 1)
            $0.pending = [item(1)]
        }
        await desk.bank.refresh()
        #expect(desk.bank.outcome == ["1 new transaction", "Checking: Sign in to your bank again."])
        #expect(desk.bank.hasFailures)
        #expect(desk.names == ["SHOP 1"])
    }

    @Test("says when there was nothing, or when it was too soon", arguments: [
        (SyncBankLinks.Reply.Status.synced, "Nothing new"),
        (.skippedRecent, "Checked less than 15 minutes ago"),
    ])
    func quiet(status: SyncBankLinks.Reply.Status, words: String) async throws {
        let desk = try await Desk([])
        desk.server.set { $0.sync = .init(results: [result(status)], pending: 0) }
        await desk.bank.refresh()
        #expect(desk.bank.outcome == [words])
    }

    @Test("asking twice asks the bank once")
    func once() async throws {
        let desk = try await Desk([])
        async let first: Void = desk.bank.refresh()
        async let second: Void = desk.bank.refresh()
        _ = await (first, second)
        #expect(desk.tools.calls.filter { $0 is SyncBankLinks }.count == 1)
        #expect(!desk.bank.isRefreshing)
    }

    @Test("lists the linked banks, and when each was last asked")
    func links() async throws {
        let desk = try await Desk([])
        #expect(desk.bank.links == nil)
        await desk.bank.loadLinks()
        #expect(desk.bank.links?.map { "\($0.account): \($0.detail)" } == ["Checking: x \u{B7} Never checked"])
        desk.tools.answer { _ in
            ListBankLinks.Reply(links: [.init(
                id: guid(50), bankAccountName: "My Bank", accountId: checking, accountName: "Checking",
                lastSyncedAt: Instant("2026-12-24T14:05:00Z"), pending: 0)])
        }
        await desk.bank.loadLinks()
        #expect(desk.bank.links?.first?.detail.replacingOccurrences(of: "\u{202F}", with: " ")
            == "My Bank \u{B7} Checked today, 2:05 PM")
    }

    @Test("removing a bank takes what was waiting with it, and one that is gone already is fine")
    func removes() async throws {
        let desk = try await Desk([item(1)])
        await desk.bank.loadLinks()
        desk.server.set { $0.pending = [] }
        let server = desk.server
        desk.tools.answer { call in
            if call is DeleteBankLink { throw ToolFailure(code: .notFound, message: "Gone.", retryable: false) }
            return try server.answer(call)
        }
        await desk.bank.remove(guid(50))
        #expect(desk.bank.links == [])
        #expect(desk.bank.removeProblem == nil)
        #expect(desk.names.isEmpty)
        await desk.bank.loadLinks()
        desk.tools.answer { _ in throw ClientError.unreachable }
        await desk.bank.remove(guid(50))
        #expect(desk.bank.links?.count == 1)
        #expect(desk.bank.removeProblem == "No connection. Try again when you are online.")
    }

    @Test("offline, it says so")
    func offline() async throws {
        let desk = try await Desk([])
        desk.tools.answer { _ in throw ClientError.unreachable }
        await desk.bank.refresh()
        #expect(desk.bank.outcome == ["No connection. Try again when you are online."])
        #expect(desk.bank.hasFailures)
    }
}

@Suite("Choosing a category")
struct CategoryListTests {
    private func shown(_ list: CategoryList) -> [String] {
        list.sections.flatMap { section in
            [section.title] + section.rows.map { "  \($0.name)" + ($0.place.map { " in \($0)" } ?? "") }
        }
    }

    @Test("offers what fits, likeliest first")
    func order() {
        #expect(shown(CategoryList(accounts, for: item(1))) == [
            "Expenses", "  Auto", "  Fuel in Auto", "Income", "  Sales",
            "Transfer to another account", "  Savings",
        ])
        #expect(CategoryList(accounts, for: item(1, "10.00")).sections.first?.title == "Income")
    }

    @Test("finds by any part of the path")
    func search() {
        #expect(shown(CategoryList(accounts, for: item(1), search: "fuel exp")) == ["Expenses", "  Fuel in Auto"])
        #expect(CategoryList(accounts, for: item(1), search: "zebra").sections.isEmpty)
    }
}
