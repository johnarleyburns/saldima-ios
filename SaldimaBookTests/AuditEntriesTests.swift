// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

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

    private func statement(_ guidDigit: String, accountDigit: String, periodEnd: String) -> Statement {
        Statement(
            guid: guid(guidDigit),
            accountGuid: guid(accountDigit),
            periodStart: "2026-01-01",
            periodEnd: periodEnd,
            beginningBalance: .zero,
            endingBalance: .zero,
            source: "local-ai-import",
            createdAt: "2026-12-01T00:00:00Z",
            reconciledAt: nil
        )
    }

    @Test("only receipt-bearing transactions (a non-nil docLink) become receipt entries")
    func filtersToReceiptsOnly() {
        let withReceipt = transaction("1", date: "2026-11-20", docLink: "receipts/a.jpg")
        let withoutReceipt = transaction("2", date: "2026-11-21", docLink: nil)

        let entries = auditEntries(transactions: [withReceipt, withoutReceipt], statementFiles: [], statements: [])

        #expect(entries.count == 1)
        #expect(entries == [.receipt(withReceipt)])
    }

    @Test("every persisted statement file becomes a statement entry, resolved against its real Statement record")
    func includesEveryStatementFileResolved() {
        let record = statement("3", accountDigit: "9", periodEnd: "2026-11-15")
        let file = StatementAuditFile(id: "\(record.guid.rawValue).pdf", url: URL(fileURLWithPath: "/tmp/a.pdf"), statementGuid: record.guid)

        let entries = auditEntries(transactions: [], statementFiles: [file], statements: [record])

        #expect(entries == [.statement(file: file, record: record)])
    }

    @Test("a statement file whose Statement record no longer exists still shows up, with no record")
    func statementFileWithoutRecordStillShows() {
        let orphanGuid = guid("4")
        let file = StatementAuditFile(id: "\(orphanGuid.rawValue).pdf", url: URL(fileURLWithPath: "/tmp/orphan.pdf"), statementGuid: orphanGuid)

        let entries = auditEntries(transactions: [], statementFiles: [file], statements: [])

        #expect(entries == [.statement(file: file, record: nil)])
    }

    @Test("receipts and statements are merged and sorted newest first, by the statement's own period end")
    func sortsNewestFirst() {
        let oldReceipt = transaction("1", date: "2026-10-01", docLink: "receipts/old.jpg")
        let newReceipt = transaction("2", date: "2026-11-30", docLink: "receipts/new.jpg")
        let midRecord = statement("3", accountDigit: "9", periodEnd: "2026-11-10")
        let midFile = StatementAuditFile(id: "\(midRecord.guid.rawValue).pdf", url: URL(fileURLWithPath: "/tmp/mid.pdf"), statementGuid: midRecord.guid)

        let entries = auditEntries(
            transactions: [oldReceipt, newReceipt],
            statementFiles: [midFile],
            statements: [midRecord]
        )

        #expect(entries.map(\.id) == [
            AuditEntry.receipt(newReceipt).id,
            AuditEntry.statement(file: midFile, record: midRecord).id,
            AuditEntry.receipt(oldReceipt).id,
        ])
    }

    @Test("a statement file with no resolvable record sorts last, not crashes")
    func unresolvedRecordSortsLast() {
        let receipt = transaction("1", date: "2026-01-01", docLink: "receipts/a.jpg")
        let orphanGuid = guid("5")
        let orphan = StatementAuditFile(id: "\(orphanGuid.rawValue).pdf", url: URL(fileURLWithPath: "/tmp/weird.pdf"), statementGuid: orphanGuid)

        let entries = auditEntries(transactions: [receipt], statementFiles: [orphan], statements: [])

        #expect(entries.last == .statement(file: orphan, record: nil))
    }
}

@Suite("Statement audit filename")
struct StatementAuditFilenameTests {
    @Test("build then parse round-trips the statement's own guid")
    func roundTrips() {
        let statementGuid = Guid(String(repeating: "7", count: 32))!
        let name = StatementAuditFilename.build(statementGuid: statementGuid)

        #expect(StatementAuditFilename.parse(name) == statementGuid)
        #expect(name.hasSuffix(".pdf"))
    }

    @Test("the same statement guid always builds the same filename -- one statement, one image")
    func isDeterministic() {
        let statementGuid = Guid(String(repeating: "8", count: 32))!

        #expect(StatementAuditFilename.build(statementGuid: statementGuid) == StatementAuditFilename.build(statementGuid: statementGuid))
    }

    @Test("an unrelated filename parses to nil instead of throwing")
    func unrelatedFilenameParsesSafely() {
        #expect(StatementAuditFilename.parse("not-one-of-ours.pdf") == nil)
    }
}

/// A real round trip through `StatementAuditStorage` (save -> disk scan)
/// feeding straight into `auditEntries` -- the exact chain
/// `BookSession.saveStatementImage`/`statementFiles()` delegate to.
/// Added investigating a real-device report that an imported statement's
/// PDF never showed up in Audits: every existing test before this one
/// only ever exercised `auditEntries` against hand-built
/// `StatementAuditFile` fixtures, never real file I/O, so a save-time or
/// scan-time failure (the real bug: a silently-`nil` re-serialized PDF
/// upstream, never reaching `saveStatementImage` at all) had no test
/// capable of catching it. This covers the save -> scan -> merge chain
/// end to end, which the app-target `ImportStatementView`/`BookSession`
/// pairing itself has no test target to exercise at all (`PDFKit`-
/// dependent, Linux-incompatible, and `project.yml`'s `Saldima` target
/// has no Xcode test target).
@Suite("Statement audit storage round trip")
struct StatementAuditStorageRoundTripTests {
    private func guid(_ digit: String) -> Guid {
        Guid(String(repeating: digit, count: 32))!
    }

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("statement-audit-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("a saved statement image is found by a fresh disk scan and merges with its real Statement record")
    func saveThenScanThenMerge() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let statementGuid = guid("9")
        let accountGuid = guid("1")
        let bytes = Data("fake pdf bytes".utf8)

        // The directory doesn't exist yet -- `save` must create it, the
        // same way a book's first-ever saved statement image would.
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        let savedURL = try StatementAuditStorage.save(bytes, statementGuid: statementGuid, directory: directory)
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
        #expect(try Data(contentsOf: savedURL) == bytes)

        // A fresh scan (a new process/launch would call this the same
        // way) finds it -- never a cached or stale list.
        let files = StatementAuditStorage.files(in: directory)
        #expect(files.count == 1)
        let file = try #require(files.first)
        #expect(file.statementGuid == statementGuid)

        let record = Statement(
            guid: statementGuid,
            accountGuid: accountGuid,
            periodStart: "2026-03-01",
            periodEnd: "2026-03-31",
            beginningBalance: .zero,
            endingBalance: .zero,
            source: "local-ai-import",
            createdAt: "2026-03-31T00:00:00Z",
            reconciledAt: nil
        )
        let entries = auditEntries(transactions: [], statementFiles: files, statements: [record])
        #expect(entries.count == 1)
        guard case .statement(let entryFile, let entryRecord) = entries[0] else {
            Issue.record("expected a statement entry")
            return
        }
        #expect(entryFile.id == file.id)
        #expect(entryRecord?.guid == statementGuid)
    }

    @Test("saving again for the same statement guid overwrites, not duplicates, its image")
    func savingTwiceOverwrites() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let statementGuid = guid("a")

        _ = try StatementAuditStorage.save(Data("first".utf8), statementGuid: statementGuid, directory: directory)
        let secondURL = try StatementAuditStorage.save(Data("second".utf8), statementGuid: statementGuid, directory: directory)

        #expect(StatementAuditStorage.files(in: directory).count == 1)
        #expect(try Data(contentsOf: secondURL) == Data("second".utf8))
    }

    @Test("scanning a directory that was never created returns empty, never throws")
    func scanningMissingDirectoryIsEmpty() {
        #expect(StatementAuditStorage.files(in: tempDirectory()).isEmpty)
    }
}
