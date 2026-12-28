// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
@testable import SaldimaTestKit

private func scheduleBook() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("schedule-\(UUID().uuidString).gnucash")
    try BookWriter.create(at: url, template: BookTemplates.personal, ids: SeededIDGenerator())
    return url
}

private func account(named name: String, in nodes: [Account]) -> Account? {
    for node in nodes {
        if node.name == name { return node }
        if let match = account(named: name, in: node.children) { return match }
    }
    return nil
}

@Suite("Scheduled transactions")
struct ScheduledTransactionTests {
    private func openBook() async throws -> (store: BookStore, checking: Guid, salary: Guid) {
        let url = try scheduleBook()
        let store = try BookStore(url: url)
        let roots = try await store.accounts()
        let checking = try #require(account(named: "Checking", in: roots)).guid
        let salary = try #require(account(named: "Salary", in: roots)).guid
        return (store, checking, salary)
    }

    private func draft(
        name: String = "Paycheck",
        checking: Guid,
        salary: Guid,
        autoCreate: Bool = false,
        autoCreateNotify: Bool = false,
        advanceCreateDays: Int = 0,
        advanceRemindDays: Int = 0,
        start: String = "2026-01-01",
        end: ScheduledEndCondition? = nil,
        recurrence: Recurrence? = nil
    ) -> ScheduledTransactionDraft {
        ScheduledTransactionDraft(
            name: name,
            autoCreate: autoCreate,
            autoCreateNotify: autoCreateNotify,
            advanceCreateDays: advanceCreateDays,
            advanceRemindDays: advanceRemindDays,
            start: start,
            end: end,
            recurrence: recurrence ?? Recurrence(periodType: .month, start: start),
            templateSplits: [
                ScheduledSplit(accountGuid: checking, value: try! Money(num: 250_000, denom: 100)),
                ScheduledSplit(accountGuid: salary, value: try! Money(num: -250_000, denom: 100)),
            ]
        )
    }

    @Test("creates a schedule and reads it back")
    func createsAndReads() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)
        let guid = try await store.createScheduledTransaction(
            draft(checking: checking, salary: salary),
            ids: ids
        )
        let all = try await store.scheduledTransactions()
        #expect(all.count == 1)
        #expect(all.first?.guid == guid)
        #expect(all.first?.name == "Paycheck")
        #expect(all.first?.enabled == true)
        #expect(all.first?.instanceCount == 0)
        let one = try await store.scheduledTransaction(guid)
        #expect(one?.templateSplits.count == 2)
    }

    @Test("rejects an invalid draft: blank name, too few splits, unbalanced, unknown account")
    func rejectsInvalidDrafts() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)
        let unknown = try #require(Guid(String(repeating: "c", count: 32)))

        var blankName = draft(checking: checking, salary: salary)
        blankName.name = "  "
        await #expect(throws: ScheduledTransactionError.invalidName) {
            try await store.createScheduledTransaction(blankName, ids: ids)
        }

        var tooFew = draft(checking: checking, salary: salary)
        tooFew.templateSplits = [ScheduledSplit(accountGuid: checking, value: .zero)]
        await #expect(throws: ScheduledTransactionError.tooFewSplits) {
            try await store.createScheduledTransaction(tooFew, ids: ids)
        }

        var unbalanced = draft(checking: checking, salary: salary)
        unbalanced.templateSplits = [
            ScheduledSplit(accountGuid: checking, value: try Money(num: 100, denom: 100)),
            ScheduledSplit(accountGuid: salary, value: try Money(num: -50, denom: 100)),
        ]
        await #expect(throws: ScheduledTransactionError.unbalanced) {
            try await store.createScheduledTransaction(unbalanced, ids: ids)
        }

        var unknownAccount = draft(checking: checking, salary: salary)
        unknownAccount.templateSplits = [
            ScheduledSplit(accountGuid: checking, value: try Money(num: 100, denom: 100)),
            ScheduledSplit(accountGuid: unknown, value: try Money(num: -100, denom: 100)),
        ]
        await #expect(throws: ScheduledTransactionError.unknownAccount(unknown)) {
            try await store.createScheduledTransaction(unknownAccount, ids: ids)
        }
    }

    @Test("updates only the restricted field set, and rejects an unknown schedule")
    func updatesRestrictedFields() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)
        let guid = try await store.createScheduledTransaction(draft(checking: checking, salary: salary), ids: ids)

        try await store.updateScheduledTransaction(
            guid,
            with: ScheduledTransactionEditDraft(
                name: "Renamed",
                enabled: false,
                autoCreate: true,
                autoCreateNotify: true,
                advanceCreateDays: 3,
                advanceRemindDays: 5
            )
        )
        let updated = try await store.scheduledTransaction(guid)
        #expect(updated?.name == "Renamed")
        #expect(updated?.enabled == false)
        #expect(updated?.autoCreate == true)
        #expect(updated?.advanceCreateDays == 3)
        #expect(updated?.start == "2026-01-01")

        let unknown = try #require(Guid(String(repeating: "c", count: 32)))
        await #expect(throws: ScheduledTransactionError.unknownScheduledTransaction(unknown)) {
            try await store.updateScheduledTransaction(
                unknown,
                with: ScheduledTransactionEditDraft(
                    name: "x", enabled: true, autoCreate: false, autoCreateNotify: false,
                    advanceCreateDays: 0, advanceRemindDays: 0
                )
            )
        }
    }

    @Test("deletes a schedule, and rejects an unknown one")
    func deletes() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)
        let guid = try await store.createScheduledTransaction(draft(checking: checking, salary: salary), ids: ids)
        try await store.deleteScheduledTransaction(guid)
        #expect(try await store.scheduledTransactions().isEmpty)

        await #expect(throws: ScheduledTransactionError.unknownScheduledTransaction(guid)) {
            try await store.deleteScheduledTransaction(guid)
        }
    }

    @Test("classifies due instances: needs approval, reminder, auto-post, and auto-post-with-notify")
    func classifiesDueInstances() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)

        let needsApproval = try await store.createScheduledTransaction(
            draft(name: "Needs approval", checking: checking, salary: salary, start: "2026-01-01"),
            ids: ids
        )
        let autoPost = try await store.createScheduledTransaction(
            draft(name: "Auto post", checking: checking, salary: salary, autoCreate: true, start: "2026-01-01"),
            ids: ids
        )
        let autoPostNotify = try await store.createScheduledTransaction(
            draft(
                name: "Auto post notify", checking: checking, salary: salary,
                autoCreate: true, autoCreateNotify: true, start: "2026-01-01"
            ),
            ids: ids
        )
        let reminder = try await store.createScheduledTransaction(
            draft(name: "Reminder", checking: checking, salary: salary, advanceRemindDays: 10, start: "2026-01-10"),
            ids: ids
        )

        let due = try await store.dueScheduledInstances(asOf: "2026-01-01")
        let byGuid = Dictionary(uniqueKeysWithValues: due.map { ($0.scheduledTransactionGuid, $0.action) })
        #expect(byGuid[needsApproval] == .needsApproval)
        #expect(byGuid[autoPost] == .autoPost)
        #expect(byGuid[autoPostNotify] == .autoPostNotify)
        #expect(byGuid[reminder] == .reminder)
    }

    @Test("check on open auto-posts, surfaces a notify entry, and leaves needs-approval/reminder for review")
    func processDueOnOpen() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)

        let needsApproval = try await store.createScheduledTransaction(
            draft(name: "Needs approval", checking: checking, salary: salary, start: "2026-01-01"),
            ids: ids
        )
        let autoPost = try await store.createScheduledTransaction(
            draft(name: "Auto post", checking: checking, salary: salary, autoCreate: true, start: "2026-01-01"),
            ids: ids
        )
        let autoPostNotify = try await store.createScheduledTransaction(
            draft(
                name: "Auto post notify", checking: checking, salary: salary,
                autoCreate: true, autoCreateNotify: true, start: "2026-01-01"
            ),
            ids: ids
        )

        let review = try await store.processDueScheduledTransactions(asOf: "2026-01-01", ids: ids)
        let reviewGuids = Set(review.map(\.scheduledTransactionGuid))
        #expect(!reviewGuids.contains(autoPost)) // silent: not in the review list
        #expect(reviewGuids.contains(autoPostNotify)) // posted, but still shown
        #expect(reviewGuids.contains(needsApproval))

        let transactions = try await store.transactions()
        #expect(transactions.count == 2) // autoPost + autoPostNotify were posted

        let autoPostRow = try await store.scheduledTransaction(autoPost)
        #expect(autoPostRow?.instanceCount == 1)
        #expect(autoPostRow?.last == "2026-01-01")
        let needsApprovalRow = try await store.scheduledTransaction(needsApproval)
        #expect(needsApprovalRow?.instanceCount == 0) // never auto-advanced
    }

    @Test("approving posts a real transaction and advances the schedule")
    func approveInstance() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)
        let guid = try await store.createScheduledTransaction(
            draft(checking: checking, salary: salary, start: "2026-01-01"), ids: ids
        )

        let txGuid = try await store.approveScheduledInstance(guid, date: "2026-01-01", ids: ids)
        let transactions = try await store.transactions()
        #expect(transactions.contains { $0.guid == txGuid })
        #expect(transactions.first { $0.guid == txGuid }?.description == "Paycheck")

        let row = try await store.scheduledTransaction(guid)
        #expect(row?.last == "2026-01-01")
        #expect(row?.instanceCount == 1)

        let unknown = try #require(Guid(String(repeating: "c", count: 32)))
        await #expect(throws: ScheduledTransactionError.unknownScheduledTransaction(unknown)) {
            try await store.approveScheduledInstance(unknown, date: "2026-01-01", ids: ids)
        }
    }

    @Test("skipping advances the schedule permanently, without posting anything")
    func skipInstance() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)
        let guid = try await store.createScheduledTransaction(
            draft(checking: checking, salary: salary, start: "2026-01-01"), ids: ids
        )

        try await store.skipScheduledInstance(guid, date: "2026-01-01")
        #expect(try await store.transactions().isEmpty)
        let row = try await store.scheduledTransaction(guid)
        #expect(row?.last == "2026-01-01")
        #expect(row?.instanceCount == 1)

        // The skipped instance never reappears (no deferred/postponed list):
        // the schedule has already moved on to the following month.
        let due = try await store.dueScheduledInstances(asOf: "2026-02-01")
        let next = due.first { $0.scheduledTransactionGuid == guid }
        #expect(next?.date == "2026-02-01")
        #expect(next?.action == .needsApproval)

        let unknown = try #require(Guid(String(repeating: "c", count: 32)))
        await #expect(throws: ScheduledTransactionError.unknownScheduledTransaction(unknown)) {
            try await store.skipScheduledInstance(unknown, date: "2026-01-01")
        }
    }

    @Test("a schedule stops producing due instances once its occurrence count is exhausted")
    func occurrenceExhaustion() async throws {
        let (store, checking, salary) = try await openBook()
        let ids = SeededIDGenerator(start: 900)
        let guid = try await store.createScheduledTransaction(
            draft(checking: checking, salary: salary, start: "2026-01-01", end: .occurrences(1)),
            ids: ids
        )

        try await store.skipScheduledInstance(guid, date: "2026-01-01")
        let due = try await store.dueScheduledInstances(asOf: "2027-01-01")
        #expect(due.contains { $0.scheduledTransactionGuid == guid } == false)
    }
}

@Suite("Whole plans")
struct WholePlanTests {
    private func open() async throws -> (store: BookStore, url: URL, bank: Guid, pay: Guid, food: Guid) {
        let url = try scheduleBook(), store = try BookStore(url: url), roots = try await store.accounts()
        func id(_ name: String) throws -> Guid { try #require(account(named: name, in: roots)).guid }
        return (store, url, try id("Checking"), try id("Salary"), try id("Groceries"))
    }

    private func xml(_ url: URL) throws -> String {
        let file = try Data(contentsOf: url)
        return try #require(BookText.xml(of: file))
    }

    @Test("what a plan enters has its words, number, notes and memos, and says which plan it came from")
    func entered() async throws {
        let (store, url, bank, pay, _) = try await open(), ids = SeededIDGenerator(start: 900)
        let plan = try await store.createScheduledTransaction(ScheduledTransactionDraft(
            name: "Pay", start: "2026-01-05", recurrence: Recurrence(periodType: .month, start: "2026-01-05"), also: [Recurrence(periodType: .endOfMonth, start: "2026-01-31")],
            templateSplits: [.init(accountGuid: bank, value: try Money(num: 100, denom: 1), memo: "Into the bank"), .init(accountGuid: pay, value: try Money(num: -100, denom: 1))],
            text: "From work", number: "7", notes: "Both days"), ids: ids)
        #expect(try await store.dueScheduledInstances(asOf: "2026-02-04").map(\.date) == ["2026-01-05", "2026-01-31"])
        let entry = try await store.approveScheduledInstance(plan, date: "2026-01-05", ids: ids)
        let found = try #require(try await store.transactions().first { $0.guid == entry })
        #expect(found.description == "From work")
        let (number, notes) = try await store.numberAndNotes(of: entry)
        #expect(number == "7" && notes == "Both days")
        #expect(found.splits.map(\.memo) == ["Into the bank", ""])
        #expect(try xml(url).contains("<slot:key>from-sched-xaction</slot:key>"))
        let kept = try #require(try await store.scheduledTransaction(plan))
        #expect(kept.isPlain && kept.text == "From work" && kept.name == "Pay" && kept.recurrences.count == 2 && kept.templateSplits.first?.memo == "Into the bank")
    }

    @Test("everything about a plan can change, and what it entered so far stays")
    func changed() async throws {
        let (store, url, bank, pay, food) = try await open(), ids = SeededIDGenerator(start: 900)
        var draft = ScheduledTransactionDraft(
            name: "Food", start: "2026-01-05", end: .occurrences(6), recurrence: Recurrence(periodType: .month, start: "2026-01-05"),
            templateSplits: [.init(accountGuid: food, value: try Money(num: 100, denom: 1)), .init(accountGuid: bank, value: try Money(num: -100, denom: 1))], notes: "Old")
        let plan = try await store.createScheduledTransaction(draft, ids: ids)
        for day in ["2026-01-05", "2026-02-05"] { _ = try await store.approveScheduledInstance(plan, date: day, ids: ids) }
        // Four are left, and saying so changes nothing.
        draft.end = .occurrences(4)
        try await store.changeScheduledTransaction(plan, to: draft, ids: ids)
        #expect(try await store.scheduledTransaction(plan)?.end == .occurrences(6))
        #expect(try await store.scheduledTransaction(plan)?.remaining == 4)
        draft.end = .occurrences(6)
        try await store.changeScheduledTransaction(plan, to: draft, ids: ids)
        #expect(try await store.scheduledTransaction(plan)?.remaining == 6)

        draft.recurrences = [Recurrence(periodType: .week, multiplier: 2, start: "2026-01-05")]
        (draft.end, draft.notes, draft.text) = (.date("2026-03-31"), "", "Market")
        draft.templateSplits = [
            .init(accountGuid: food, value: try Money(num: 30, denom: 1)), .init(accountGuid: pay, value: try Money(num: 12, denom: 1)),
            .init(accountGuid: bank, value: try Money(num: -42, denom: 1)),
        ]
        try await store.changeScheduledTransaction(plan, to: draft, ids: ids)
        let again = try BookStore(url: url), now = try #require(try await again.scheduledTransaction(plan))
        #expect(now.last == "2026-02-05" && now.instanceCount == 2 && now.end == .date("2026-03-31") && now.remaining == nil)
        #expect(now.text == "Market" && now.notes.isEmpty && now.templateSplits.map(\.accountGuid) == [food, pay, bank])
        #expect(try await again.plannedEntries(from: "2026-01-01", to: "2026-12-31").map(\.day) == ["2026-02-16", "2026-03-02", "2026-03-16", "2026-03-30"])
        #expect(!(try xml(url).contains("rem-occur")))
        #expect(try await again.transactions().count == 2)
    }

    @Test("a plan with a formula stays as it is, and is never entered with a wrong amount")
    func formula() async throws {
        let (store, url, bank, _, food) = try await open(), ids = SeededIDGenerator(start: 900)
        var draft = ScheduledTransactionDraft(
            name: "Power", autoCreate: true, start: "2026-01-05", recurrence: Recurrence(periodType: .month, start: "2026-01-05"),
            templateSplits: [.init(accountGuid: food, value: try Money(num: 100, denom: 1)), .init(accountGuid: bank, value: try Money(num: -100, denom: 1))])
        let plan = try await store.createScheduledTransaction(draft, ids: ids)
        let text = try xml(url).replacing("type=\"string\">100.00<", with: "type=\"string\">amount<").replacing("type=\"numeric\">100/1<", with: "type=\"numeric\">0/1<")
        let other = url.deletingLastPathComponent().appendingPathComponent("formula-\(UUID().uuidString).gnucash")
        try Data(text.utf8).write(to: other)
        let again = try BookStore(url: other)
        #expect(try await again.scheduledTransaction(plan)?.isPlain == false)
        await #expect(throws: FormulaError.unknown("amount")) { try await again.approveScheduledInstance(plan, date: "2026-01-05", ids: ids) }
        try await again.processDueScheduledTransactions(asOf: "2026-01-05", ids: ids)
        #expect(try await again.transactions().isEmpty)
        // The rest of it can change.
        draft.enabled = false
        draft.templateSplits = []
        try await again.changeScheduledTransaction(plan, to: draft, ids: ids)
        #expect(try await again.scheduledTransaction(plan)?.enabled == false)
        #expect(try xml(other).contains(">amount<"))
    }
}
