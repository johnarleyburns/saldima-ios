// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// A persisted statement image is named after the real `Statement`
/// record it documents (landed in this engine concurrently with the
/// Audits feature this file backs) -- so the file and the record it
/// belongs to are the same guid, never a separate, invented foreign
/// key. Kept here, not buried inline in `BookSession`'s file-system
/// code, so it has a real round-trip test.
public enum StatementAuditFilename {
    /// The filename a statement image is saved under: its own
    /// `Statement.guid`, plus the extension. One statement has at most
    /// one saved image, so this is also naturally unique -- no random
    /// component needed, unlike a scheme keyed by account and date.
    public static func build(statementGuid: Guid) -> String {
        "\(statementGuid.rawValue).pdf"
    }

    /// Recovers the `Statement.guid` from a filename `build` produced.
    /// `nil` (never throws) for anything that doesn't parse -- a
    /// corrupt or unrelated file sitting in the same directory should
    /// never crash the Audits list, just show up with less detail.
    public static func parse(_ filename: String) -> Guid? {
        Guid((filename as NSString).deletingPathExtension)
    }
}

/// Portable (no SwiftUI/PDFKit) statement-image file I/O, factored out of
/// `BookSession` so the real save -> disk-scan -> `auditEntries` merge
/// chain has an integration-style test in `SaldimaCoreTests` -- the whole
/// chain used to be untestable (app-target-only, and `BookSession`'s own
/// methods were private), which investigation into a real-device "PDF
/// missing from Audits" report found was exactly why a silent failure
/// elsewhere in that chain (re-serializing a PDF via `PDFDocument
/// .dataRepresentation()`, which can return `nil`) shipped undetected.
/// `BookSession.saveStatementImage`/`statementFiles()` delegate to this
/// rather than duplicating the directory-scan/write logic.
public enum StatementAuditStorage {
    /// Writes `data` under `directory` (created if needed), named after
    /// `statementGuid` (`StatementAuditFilename.build`), and returns the
    /// file's own URL. Throws rather than swallowing a write failure --
    /// `BookSession` still decides how to surface that to its own
    /// `lastError`.
    @discardableResult
    public static func save(_ data: Data, statementGuid: Guid, directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        SaldimaFileProtection.protect(directory)
        let url = directory.appendingPathComponent(StatementAuditFilename.build(statementGuid: statementGuid))
        try data.write(to: url, options: SaldimaFileProtection.completeAtomicWrite)
        return url
    }

    /// Every statement image file under `directory`, freshly scanned off
    /// disk every call -- never cached -- so a file saved moments earlier
    /// is always picked up. Empty (never throws) for a missing directory,
    /// matching `BookSession.statementFiles()`'s own long-standing
    /// contract.
    public static func files(in directory: URL) -> [StatementAuditFile] {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else {
            return []
        }
        return urls.map { url in
            StatementAuditFile(
                id: url.lastPathComponent,
                url: url,
                statementGuid: StatementAuditFilename.parse(url.lastPathComponent)
            )
        }
    }
}

/// One persisted statement image on disk (today, always a source PDF
/// from "Process Statement with Local AI"), as `BookSession.statementFiles()`
/// finds it. `statementGuid` is `nil` only for a file that doesn't parse
/// as one `StatementAuditFilename` built (shouldn't happen for a file
/// this app wrote itself, but never trusted blindly).
public struct StatementAuditFile: Sendable, Hashable, Identifiable {
    public let id: String
    public let url: URL
    public let statementGuid: Guid?

    public init(id: String, url: URL, statementGuid: Guid?) {
        self.id = id
        self.url = url
        self.statementGuid = statementGuid
    }
}

/// One row the Audits screen shows: a receipt photo attached to a posted
/// transaction (GnuCash's own "Associate File/Location"), or a persisted
/// statement image together with the real `Statement` record it
/// documents, when one is still found (a statement record can outlive
/// its image, or vice versa, so this is looked up, never assumed). A
/// new, Saldima-only concept -- no desktop GnuCash screen covers "every
/// kept image in one place" -- so the merge/sort rule lives here, in
/// `SaldimaCore`, purely so it has a real unit test; `AuditsView` itself
/// is a thin SwiftUI wrapper around `auditEntries`.
public enum AuditEntry: Sendable, Hashable, Identifiable {
    case receipt(StoredTransaction)
    case statement(file: StatementAuditFile, record: Statement?)

    public var id: String {
        switch self {
        case .receipt(let transaction): "receipt-\(transaction.guid.rawValue)"
        case .statement(let file, _): "statement-\(file.id)"
        }
    }

    /// Plain `yyyy-MM-dd`-comparable sort key -- `auditEntries` below
    /// sorts newest first by this. A statement file whose record can't
    /// be found (or has none) sorts last, never crashes.
    public var sortKey: String {
        switch self {
        case .receipt(let transaction): String(transaction.date.prefix(10))
        case .statement(_, let record): record?.periodEnd ?? ""
        }
    }
}

/// Every receipt-bearing transaction and every persisted statement file,
/// merged and sorted newest first -- the Audits screen's whole model.
/// `statements` is the book's real `Statement` records (`BookSession
/// .statements`), cross-referenced by `statementFiles`' own
/// `statementGuid` so each image is shown with its real account/period/
/// balance, not just a filename.
public func auditEntries(
    transactions: [StoredTransaction],
    statementFiles: [StatementAuditFile],
    statements: [Statement]
) -> [AuditEntry] {
    let receipts = transactions.filter { $0.docLink != nil }.map(AuditEntry.receipt)
    let statementsByGuid = Dictionary(uniqueKeysWithValues: statements.map { ($0.guid, $0) })
    let statementEntries = statementFiles.map { file in
        AuditEntry.statement(file: file, record: file.statementGuid.flatMap { statementsByGuid[$0] })
    }
    return (receipts + statementEntries).sorted { $0.sortKey > $1.sortKey }
}
