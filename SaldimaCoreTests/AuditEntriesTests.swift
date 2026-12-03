// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaCore

@Suite("Audit entries")
struct AuditEntriesTests {
    private func guid(_ digit: String) -> Guid {
        Guid(String(repeating: digit, count: 32))!
    }

    private func transaction(_ guidDigit: String, date: String, docLink: String?) -> StoredTransaction {
        StoredTransaction(
            guid: guid(guidDigit),
            date: date,
            description: "Transaction \(guidDigit)",
            splits: [],
            docLink: docLink
        )
    }

    @Test("only receipt-bearing transactions (a non-nil docLink) become receipt entries")
    func filtersToReceiptsOnly() {
        let withReceipt = transaction("1", date: "2026-11-20", docLink: "receipts/a.jpg")
        let withoutReceipt = transaction("2", date: "2026-11-21", docLink: nil)

        let entries = auditEntries(transactions: [withReceipt, withoutReceipt], statementFiles: [])

        #expect(entries.count == 1)
        #expect(entries == [.receipt(withReceipt)])
    }

    @Test("every persisted statement file becomes a statement entry")
    func includesEveryStatementFile() {
        let file = StatementAuditFile(
            id: "a.pdf",
            url: URL(fileURLWithPath: "/tmp/a.pdf"),
            accountGuid: guid("3"),
            date: "2026-11-15"
        )

        let entries = auditEntries(transactions: [], statementFiles: [file])

        #expect(entries == [.statement(file)])
    }

    @Test("receipts and statements are merged and sorted newest first")
    func sortsNewestFirst() {
        let oldReceipt = transaction("1", date: "2026-10-01", docLink: "receipts/old.jpg")
        let newReceipt = transaction("2", date: "2026-11-30", docLink: "receipts/new.jpg")
        let midStatement = StatementAuditFile(
            id: "mid.pdf",
            url: URL(fileURLWithPath: "/tmp/mid.pdf"),
            accountGuid: guid("3"),
            date: "2026-11-10"
        )

        let entries = auditEntries(
            transactions: [oldReceipt, newReceipt],
            statementFiles: [midStatement]
        )

        #expect(entries.map(\.id) == [
            AuditEntry.receipt(newReceipt).id,
            AuditEntry.statement(midStatement).id,
            AuditEntry.receipt(oldReceipt).id,
        ])
    }

    @Test("a statement file whose date never parsed sorts last, not crashes")
    func unparseableDateSortsLast() {
        let receipt = transaction("1", date: "2026-01-01", docLink: "receipts/a.jpg")
        let undated = StatementAuditFile(id: "weird.pdf", url: URL(fileURLWithPath: "/tmp/weird.pdf"), accountGuid: nil, date: nil)

        let entries = auditEntries(transactions: [receipt], statementFiles: [undated])

        #expect(entries.last == .statement(undated))
    }
}

@Suite("Statement audit filename")
struct StatementAuditFilenameTests {
    @Test("build then parse round-trips the account guid and date")
    func roundTrips() {
        let accountGuid = Guid(String(repeating: "7", count: 32))!
        let name = StatementAuditFilename.build(accountGuid: accountGuid, date: "2026-11-30")

        let parsed = StatementAuditFilename.parse(name)

        #expect(parsed.accountGuid == accountGuid)
        #expect(parsed.date == "2026-11-30")
        #expect(name.hasSuffix(".pdf"))
    }

    @Test("two filenames built for the same account and date are still unique")
    func staysUniquePerCall() {
        let accountGuid = Guid(String(repeating: "8", count: 32))!
        let first = StatementAuditFilename.build(accountGuid: accountGuid, date: "2026-11-30")
        let second = StatementAuditFilename.build(accountGuid: accountGuid, date: "2026-11-30")

        #expect(first != second)
    }

    @Test("an unrelated filename parses to nil fields instead of throwing")
    func unrelatedFilenameParsesSafely() {
        let parsed = StatementAuditFilename.parse("not-one-of-ours.pdf")

        #expect(parsed.accountGuid == nil)
    }
}
