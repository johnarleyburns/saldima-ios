// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
@testable import SaldimaTestKit

private func journalBook() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("journal-\(UUID().uuidString).gnucash")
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

@Suite("Journal posting")
struct JournalTests {
    @Test("posts a balanced entry, updates balances and reopens")
    func postsAndPersists() async throws {
        let url = try journalBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 900)
        let roots = try await store.accounts()
        let checking = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let tx = try await store.post(
            date: "2025-02-01",
            description: "Salary",
            splits: [
                StoredSplit(accountGuid: checking.guid, value: try Money(num: 250_000, denom: 100)),
                StoredSplit(accountGuid: salary.guid, value: try Money(num: -250_000, denom: 100)),
            ],
            ids: ids
        )
        #expect(try await store.transactions().count == 1)
        let balances = try await store.balances()
        #expect(balances[checking.guid] == (try Money(num: 2_500, denom: 1)))
        #expect(balances[salary.guid] == (try Money(num: -2_500, denom: 1)))
        await store.close()

        let reopened = try BookStore(url: url)
        let transactions = try await reopened.transactions()
        #expect(transactions.count == 1)
        #expect(transactions.first?.guid == tx)
        #expect(transactions.first?.description == "Salary")
        #expect(transactions.first?.date.hasPrefix("2025-02-01") == true)
        await reopened.close()
    }

    @Test("rejects unbalanced, unknown and invalid journals")
    func rejections() async throws {
        let url = try journalBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 901)
        let roots = try await store.accounts()
        let checking = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))
        let unknown = Guid(String(repeating: "c", count: 32))!

        await #expect(throws: JournalError.unbalanced) {
            try await store.post(
                date: "2025-02-01",
                description: "Bad",
                splits: [
                    StoredSplit(accountGuid: checking.guid, value: try Money(num: 100, denom: 100)),
                    StoredSplit(accountGuid: salary.guid, value: try Money(num: -90, denom: 100)),
                ],
                ids: ids
            )
        }
        await #expect(throws: JournalError.unknownAccount(unknown)) {
            try await store.post(
                date: "2025-02-01",
                description: "Unknown",
                splits: [
                    StoredSplit(accountGuid: checking.guid, value: try Money(num: 100, denom: 100)),
                    StoredSplit(accountGuid: unknown, value: try Money(num: -100, denom: 100)),
                ],
                ids: ids
            )
        }
        await #expect(throws: JournalError.invalidDate) {
            try await store.post(
                date: "02/01/2025",
                description: "Bad date",
                splits: [
                    StoredSplit(accountGuid: checking.guid, value: try Money(num: 100, denom: 100)),
                    StoredSplit(accountGuid: salary.guid, value: try Money(num: -100, denom: 100)),
                ],
                ids: ids
            )
        }
        await store.close()
    }
}

extension JournalTests {
    @Test("attaches, reads and removes a receipt (GnuCash's doc-link) on a posted transaction")
    func receiptAttachment() async throws {
        let url = try journalBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator()
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let rent = try #require(account(named: "Rent", in: roots))

        let txGuid = try await store.post(
            date: "2026-03-01",
            description: "Office supplies",
            splits: [
                StoredSplit(accountGuid: bank.guid, value: try Money(num: -4200, denom: 100)),
                StoredSplit(accountGuid: rent.guid, value: try Money(num: 4200, denom: 100)),
            ],
            receiptPath: "receipts/one.jpg",
            ids: ids
        )
        var transactions = try await store.transactions()
        #expect(transactions.first { $0.guid == txGuid }?.docLink == "receipts/one.jpg")

        try await store.attachReceipt("receipts/two.jpg", to: txGuid)
        transactions = try await store.transactions()
        #expect(transactions.first { $0.guid == txGuid }?.docLink == "receipts/two.jpg")

        try await store.attachReceipt(nil, to: txGuid)
        transactions = try await store.transactions()
        #expect(transactions.first { $0.guid == txGuid }?.docLink == nil)

        await store.close()
    }
}

extension JournalTests {
    @Test("tags a posted transaction with a SimpleFIN id, round-tripping through serialize/reparse")
    func simplefinIdTagging() async throws {
        let url = try journalBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator()
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let groceries = try #require(account(named: "Groceries", in: roots))

        let txGuid = try await store.post(
            date: "2026-03-02",
            description: "Trader Joe's",
            splits: [
                StoredSplit(accountGuid: bank.guid, value: try Money(num: -4500, denom: 100)),
                StoredSplit(accountGuid: groceries.guid, value: try Money(num: 4500, denom: 100)),
            ],
            simplefinId: "TXN-set-at-post",
            ids: ids
        )
        var transactions = try await store.transactions()
        #expect(transactions.first { $0.guid == txGuid }?.simplefinId == "TXN-set-at-post")

        // Untagged by default: a plain, hand-entered posting (no
        // `simplefinId` argument) never gets one.
        let manualGuid = try await store.post(
            date: "2026-03-03",
            description: "Cash withdrawal",
            splits: [
                StoredSplit(accountGuid: bank.guid, value: try Money(num: -2000, denom: 100)),
                StoredSplit(accountGuid: groceries.guid, value: try Money(num: 2000, denom: 100)),
            ],
            ids: ids
        )
        transactions = try await store.transactions()
        #expect(transactions.first { $0.guid == manualGuid }?.simplefinId == nil)

        // Round-trips through an actual close/reopen -- serialize to XML
        // on disk and reparse -- not just the in-memory tree.
        await store.close()
        let reopened = try BookStore(url: url)
        let reopenedTransactions = try await reopened.transactions()
        #expect(reopenedTransactions.first { $0.guid == txGuid }?.simplefinId == "TXN-set-at-post")
        #expect(reopenedTransactions.first { $0.guid == manualGuid }?.simplefinId == nil)
        await reopened.close()
    }
}

extension JournalTests {
    @Test("reconciles a split, requires a date to mark it reconciled, and rejects unknown ids")
    func reconcile() async throws {
        let url = try journalBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator()
        let roots = try await store.accounts()
        let checking = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let txGuid = try await store.post(
            date: "2026-02-01",
            description: "Coffee",
            splits: [
                StoredSplit(accountGuid: checking.guid, value: try Money(num: -500, denom: 100)),
                StoredSplit(accountGuid: salary.guid, value: try Money(num: 500, denom: 100)),
            ],
            ids: ids
        )
        var transactions = try await store.transactions()
        let bankSplitGuid = try #require(
            transactions.first { $0.guid == txGuid }?.splits.first { $0.accountGuid == checking.guid }?.guid
        )

        try await store.setSplitReconcileState(
            transactionGuid: txGuid,
            splitGuid: bankSplitGuid,
            state: "c",
            reconcileDate: nil
        )
        transactions = try await store.transactions()
        var split = try #require(
            transactions.first { $0.guid == txGuid }?.splits.first { $0.guid == bankSplitGuid }
        )
        #expect(split.reconcileState == "c")
        #expect(split.reconcileDate == nil)

        try await store.setSplitReconcileState(
            transactionGuid: txGuid,
            splitGuid: bankSplitGuid,
            state: "y",
            reconcileDate: "2026-02-05 00:00:00 +0000"
        )
        transactions = try await store.transactions()
        split = try #require(
            transactions.first { $0.guid == txGuid }?.splits.first { $0.guid == bankSplitGuid }
        )
        #expect(split.reconcileState == "y")
        #expect(split.reconcileDate == "2026-02-05 00:00:00 +0000")

        // Reconciling again with a new date updates it in place.
        try await store.setSplitReconcileState(
            transactionGuid: txGuid,
            splitGuid: bankSplitGuid,
            state: "y",
            reconcileDate: "2026-02-06 00:00:00 +0000"
        )
        transactions = try await store.transactions()
        split = try #require(
            transactions.first { $0.guid == txGuid }?.splits.first { $0.guid == bankSplitGuid }
        )
        #expect(split.reconcileDate == "2026-02-06 00:00:00 +0000")

        try await store.setSplitReconcileState(
            transactionGuid: txGuid,
            splitGuid: bankSplitGuid,
            state: "n",
            reconcileDate: nil
        )
        transactions = try await store.transactions()
        split = try #require(
            transactions.first { $0.guid == txGuid }?.splits.first { $0.guid == bankSplitGuid }
        )
        #expect(split.reconcileState == "n")
        #expect(split.reconcileDate == nil)

        await #expect(throws: JournalError.missingReconcileDate) {
            try await store.setSplitReconcileState(
                transactionGuid: txGuid,
                splitGuid: bankSplitGuid,
                state: "y",
                reconcileDate: nil
            )
        }
        let unknown = Guid(String(repeating: "f", count: 32))!
        await #expect(throws: JournalError.unknownTransaction(unknown)) {
            try await store.setSplitReconcileState(
                transactionGuid: unknown,
                splitGuid: bankSplitGuid,
                state: "c",
                reconcileDate: nil
            )
        }
        await #expect(throws: JournalError.unknownSplit(unknown)) {
            try await store.setSplitReconcileState(
                transactionGuid: txGuid,
                splitGuid: unknown,
                state: "c",
                reconcileDate: nil
            )
        }

        await store.close()
    }

    @Test("voids a transaction, zeroing its balance effect without deleting it, then unvoids it")
    func voidAndUnvoid() async throws {
        let url = try journalBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator()
        let roots = try await store.accounts()
        let checking = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let txGuid = try await store.post(
            date: "2026-02-01",
            description: "Coffee",
            splits: [
                StoredSplit(accountGuid: checking.guid, value: try Money(num: -500, denom: 100)),
                StoredSplit(accountGuid: salary.guid, value: try Money(num: 500, denom: 100)),
            ],
            ids: ids
        )
        let bankSplitGuid = try #require(
            (try await store.transactions()).first { $0.guid == txGuid }?.splits
                .first { $0.accountGuid == checking.guid }?.guid
        )
        try await store.setSplitReconcileState(
            transactionGuid: txGuid,
            splitGuid: bankSplitGuid,
            state: "c",
            reconcileDate: nil
        )

        try await store.voidTransaction(txGuid, reason: "Entered in error", voidTime: "2026-02-10 00:00:00 +0000")
        var transactions = try await store.transactions()
        var voided = try #require(transactions.first { $0.guid == txGuid })
        #expect(voided.voided == true)
        #expect(voided.voidReason == "Entered in error")
        #expect(voided.voidTime == "2026-02-10 00:00:00 +0000")
        var bankSplit = try #require(voided.splits.first { $0.guid == bankSplitGuid })
        #expect(bankSplit.value.num == 0)
        #expect(bankSplit.reconcileState == "v")
        #expect(bankSplit.voidFormerValue == (try Money(num: -500, denom: 100)))

        // Zeroed, so it no longer affects any balance.
        let balances = try await store.balances()
        #expect(balances[checking.guid]?.num == 0)

        await store.close()
        let reopened = try BookStore(url: url)
        transactions = try await reopened.transactions()
        voided = try #require(transactions.first { $0.guid == txGuid })
        #expect(voided.voided == true)
        #expect(voided.splits.first { $0.guid == bankSplitGuid }?.value.num == 0)

        try await reopened.unvoidTransaction(txGuid)
        transactions = try await reopened.transactions()
        let unvoided = try #require(transactions.first { $0.guid == txGuid })
        #expect(unvoided.voided == false)
        #expect(unvoided.voidReason == nil)
        bankSplit = try #require(unvoided.splits.first { $0.guid == bankSplitGuid })
        #expect(bankSplit.value == (try Money(num: -500, denom: 100)))
        #expect(bankSplit.reconcileState == "n")
        #expect(bankSplit.voidFormerValue == nil)

        await reopened.close()
    }

    @Test("refuses to void an unknown transaction, a blank reason, or an already-voided one; refuses to unvoid an unvoided one")
    func voidValidation() async throws {
        let url = try journalBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator()
        let roots = try await store.accounts()
        let checking = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let txGuid = try await store.post(
            date: "2026-02-01",
            description: "Coffee",
            splits: [
                StoredSplit(accountGuid: checking.guid, value: try Money(num: -500, denom: 100)),
                StoredSplit(accountGuid: salary.guid, value: try Money(num: 500, denom: 100)),
            ],
            ids: ids
        )
        let unknown = Guid(String(repeating: "f", count: 32))!

        await #expect(throws: JournalError.unknownTransaction(unknown)) {
            try await store.voidTransaction(unknown, reason: "x", voidTime: "2026-02-10 00:00:00 +0000")
        }
        await #expect(throws: JournalError.blankVoidReason) {
            try await store.voidTransaction(txGuid, reason: "   ", voidTime: "2026-02-10 00:00:00 +0000")
        }
        await #expect(throws: JournalError.notVoided(txGuid)) {
            try await store.unvoidTransaction(txGuid)
        }

        try await store.voidTransaction(txGuid, reason: "Entered in error", voidTime: "2026-02-11 00:00:00 +0000")
        await #expect(throws: JournalError.alreadyVoided(txGuid)) {
            try await store.voidTransaction(txGuid, reason: "Again", voidTime: "2026-02-12 00:00:00 +0000")
        }
        await #expect(throws: JournalError.unknownTransaction(unknown)) {
            try await store.unvoidTransaction(unknown)
        }

        await store.close()
    }
}
