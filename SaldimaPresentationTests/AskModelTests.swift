// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Questions about the ledger that GnuCash wrote. It is June 16, 2027.
@MainActor
@Suite("Asking about the book")
struct AskModelTests {
    private let phone = Phone()

    private func open() async throws -> (model: AskModel, overview: OverviewModel, tools: LocalBook) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/ledger-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Ledger.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        return (AskModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when), overview, tools)
    }

    /// One answer after the other.
    private func assistant(_ replies: String...) -> FakeAssistant {
        let left = Mutex(replies)
        return FakeAssistant { _ in left.withLock { $0.isEmpty ? "{}" : $0.removeFirst() } }
    }

    private nonisolated static func look(_ what: String, from: String = "null", to: String = "null", words: String = "null", account: String = "null") -> String {
        #"{"looks":[{"what":"\#(what)","from":\#(from),"to":\#(to),"words":\#(words),"account":\#(account)}],"answer":"","entries":[]}"#
    }

    private nonisolated static func answer(_ text: String, entries: String = "") -> String { #"{"looks":[],"answer":"\#(text)","entries":[\#(entries)]}"# }

    @Test("it gets what it asks for, added up by the app, and answers")
    func answers() async throws {
        let (model, _, _) = try await open()
        let claude = assistant(Self.look("entries", from: "\"2026-01-01\"", to: "\"2026-12-31\"", words: "\"rent\""), Self.answer("You paid $3,240.00 of rent in 2026."))
        await model.ask(claude, " How much rent did I pay in 2026? ")
        #expect(model.problem == nil && model.asking == nil)
        let answer = try #require(model.answer(to: "How much rent did I pay in 2026?"))
        #expect(answer.text == "You paid $3,240.00 of rent in 2026." && answer.unknown.isEmpty && answer.entries.isEmpty)
        #expect(claude.questions.count == 2 && claude.questions[0].material.contains(#""looked_up":[]"#))
        #expect(claude.questions[1].material.contains(#"{"amount":"3240.00","name":"Expenses:Rent"}"#), "\(claude.questions[1].material)")
        #expect(model.answer(to: "Something else") == nil)
    }

    @Test("statements are looked up, too")
    func statements() async throws {
        let (model, _, _) = try await open()
        let claude = assistant(Self.look("income_statement", from: "\"2026-01-01\"", to: "\"2026-12-31\""), Self.look("balance_sheet", to: "\"2026-12-31\""), Self.answer("Yes."))
        await model.ask(claude, "Am I doing well?")
        #expect(model.answer?.text == "Yes.")
        let sent = try #require(claude.questions.last?.material)
        #expect(sent.contains(#""amount":"3240.00","depth":1,"name":"Rent""#) && sent.contains("balance_sheet"), "\(sent)")
    }

    @Test("an amount that nobody looked up is asked about once, and then marked")
    func numbers() async throws {
        let (model, _, _) = try await open()
        let claude = assistant(Self.answer("About $9,999.99."), Self.answer("It is $9,999.99."))
        await model.ask(claude, "How much?")
        #expect(claude.questions.count == 2 && claude.questions[1].material.contains("9,999.99"))
        #expect(model.answer?.unknown == ["9,999.99"])
        #expect(BookQuestion.amounts(in: "On 31.12.2026 and 2026-12-31, in 2026: 1.234,50 €, 12 entries, 5 000 and $7.10.") == ["1.234,50", "7.10"])
        #expect(BookQuestion.amounts(in: "1\u{a0}234,50 or ١٢٣٫٤٥").count == 2)
    }

    @Test("an entry is proposed and never saved, and one that makes no sense is left out")
    func entries() async throws {
        let (model, overview, tools) = try await open()
        let accounts = BookQuestion("", today: Day("2027-06-16")!, currency: "USD", accounts: overview.overview?.accounts ?? []).accounts
        let bank = try #require(accounts.firstIndex { $0.name == "Bank" }) + 1, rent = try #require(accounts.firstIndex { $0.name == "Rent" }) + 1
        let claude = assistant(Self.answer(
            "Here it is.",
            entries: #"{"day":"2027-06-01","text":"Rent for June","amount":"810.00","from":\#(bank),"to":\#(rent)},{"day":"2027-06-01","text":"No","amount":"-5","from":\#(bank),"to":\#(rent)},{"day":"June","text":"No","amount":"5","from":1,"to":999}"#))
        let changes = overview.changes
        await model.ask(claude, "Enter 810 for the June rent")
        let proposed = try #require(model.answer?.entries)
        #expect(proposed.map(\.text) == ["Rent for June"] && proposed.first?.from.name == "Bank" && proposed.first?.to.name == "Rent")
        #expect(overview.changes == changes)

        let entry = EntryModel(in: nil, tools: tools, overview: overview, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)), clock: phone.clock, ids: phone.ids, when: phone.when)
        entry.start(proposed[0])
        #expect(entry.kind == .expense && entry.canSave && !entry.isSaved)
    }

    @Test("one that never stops asking is stopped, and a trouble is told in words")
    func troubles() async throws {
        let (model, _, _) = try await open()
        let endless = FakeAssistant { _ in Self.look("entries") }
        await model.ask(endless, "What?")
        #expect(endless.questions.count == 7 && model.answer == nil && model.problem == AssistantTrouble.unreadable.text("Claude"))
        await model.ask(FakeAssistant { _ in throw AssistantTrouble.offline }, "What?")
        #expect(model.problem == AssistantTrouble.offline.text("Claude"))
        let wrong = assistant(Self.look("entries", from: "\"soon\""), Self.look("entries", account: "999"), Self.answer("I cannot tell."))
        await model.ask(wrong, "What?")
        #expect(model.answer?.text == "I cannot tell." && wrong.questions.last?.material.contains("no account with this number") == true)
    }

    @Test("long numbers stay on the phone")
    func privacy() async throws {
        let (model, _, _) = try await open()
        let claude = assistant(Self.look("entries"), Self.answer("Done."))
        await model.ask(claude, "Everything?")
        let sent = claude.questions.map(\.material).joined()
        #expect(sent.firstMatch(of: /"(?:text|name|account)":"[^"]*[0-9]{4,}/) == nil)
    }

    @Test("it sees what the audit found, and a change that it proposes waits for a person")
    func changes() async throws {
        let (model, overview, tools) = try await open()
        let accounts = BookQuestion("", today: Day("2027-06-16")!, currency: "USD", accounts: overview.overview?.accounts ?? []).accounts
        let bank = try #require(accounts.firstIndex { $0.name == "Bank" }) + 1, rent = try #require(accounts.firstIndex { $0.name == "Rent" }) + 1
        let other = try #require(accounts.firstIndex { $0.type == "EXPENSE" && $0.name != "Rent" && !$0.placeholder }) + 1
        let claude = assistant(
            Self.look("audit"), Self.look("names"), Self.look("invoices"), Self.look("reconciliations"), Self.look("entries", words: "\"rent\""),
            #"{"looks":[],"answer":"Look at these.","entries":[],"changes":[{"entry":1,"from":\#(rent),"to":\#(other)},{"entry":1,"from":\#(rent),"to":\#(other)},{"entry":1,"from":\#(bank),"to":\#(other)},{"entry":999,"from":\#(rent),"to":\#(other)},{"entry":1,"from":\#(rent),"to":\#(rent)}]}"#)
        await model.ask(claude, "Audit my book")
        #expect(model.problem == nil)
        let sent = try #require(claude.questions.last?.material)
        #expect(sent.contains("reconciled") && sent.contains(#""count":"#) && sent.contains(#""number":1"#), "\(sent)")
        #expect(!sent.contains("could not be looked up"), "\(sent)")
        let moves = try #require(model.answer?.moves)
        try #require(moves.count == 1)
        #expect(moves[0].from == "Rent" && moves[0].to == accounts[other - 1].name)
        func side() async throws -> Guid? { try await tools.call(SearchTransactions(query: "rent", limit: 500)).transactions.first { $0.guid == moves[0].move.transactionId }?.splits.first { $0.splitId == moves[0].move.splitId }?.accountGuid }
        #expect(try await side() == accounts[rent - 1].id)
        var hasChanged = false
        await model.make(moves) { hasChanged = true }
        #expect(model.problem == nil && hasChanged && model.answer?.moves.isEmpty == true)
        #expect(try await side() == accounts[other - 1].id)
    }

    @Test("what is fine stays fine, also in a copy of the book")
    func fine() async throws {
        let (_, overview, tools) = try await open()
        let store = try await tools.opened().store
        let loose = try await store.createAccount(.init(name: "Imbalance-USD", type: .bank), ids: phone.ids)
        let rent = try #require(try await tools.call(SearchTransactions(query: "rent", limit: 500)).transactions.first { one in one.splits.contains { $0.accountPath.hasSuffix("Rent") } })
        let side = try #require(rent.splits.first { $0.accountPath.hasSuffix("Rent") }), id = try #require(side.splitId)
        _ = try await tools.call(MoveSides(moves: [.init(transactionId: rent.guid, splitId: id, accountId: loose)]))
        await overview.refresh()

        let model = BookCheckModel(tools: tools, overview: overview, when: phone.when) { await overview.refreshAfterChange() }
        await model.load()
        #expect(model.isAudited && model.notice == "Everything in this book adds up.")
        let group = try #require(model.groups.first { $0.kind == .unplaced }), finding = try #require(group.findings.first)
        #expect(group.findings.count == 1 && finding.transactionId == rent.guid && model.header(of: finding)?.id == rent.guid && model.title(of: finding) == rent.description)
        #expect(model.detail(of: finding).hasSuffix("Imbalance-USD \u{2192} Rent"), "\(model.detail(of: finding))")

        await model.setFine(finding, true)
        #expect(!model.groups.contains { $0.kind == .unplaced } && model.countFine == 1)
        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let other = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(phone.books.fine(of: other.id) == phone.books.fine(of: book.id) && phone.books.fine(of: other.id) != nil)
        await model.load()
        #expect(model.countFine == 1)
        model.showsFine = true
        #expect(model.groups.map(\.kind) == [.unplaced])
        await model.setFine(finding, false)
        #expect(model.countFine == 0 && !model.showsFine && model.groups.contains { $0.kind == .unplaced })

        await model.make(model.moves(in: try #require(model.groups.first { $0.kind == .unplaced })))
        #expect(!model.groups.contains { $0.kind == .unplaced } && model.notice == "Everything in this book adds up.")
        // Nothing moves to where it cannot be.
        await #expect(throws: (any Error).self) { try await tools.call(MoveSides(moves: [.init(transactionId: rent.guid, splitId: id, accountId: rent.guid)])) }
    }
}
