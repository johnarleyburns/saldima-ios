// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A persisted statement image's filename encodes the account it was
/// imported into and the date it was captured -- there is no `Statement`
/// record in this engine yet to give the file a real foreign key (see
/// the Audits feature's own PR notes), so this filename encoding is the
/// whole of that association. Kept here, not buried inline in
/// `BookSession`'s file-system code, so it has a real round-trip test.
public enum StatementAuditFilename {
    /// A new, unique filename for a statement image saved against
    /// `accountGuid` on `date` (plain `yyyy-MM-dd`). The UUID component
    /// only guarantees uniqueness; it carries no meaning of its own.
    public static func build(accountGuid: Guid, date: String) -> String {
        "\(accountGuid.rawValue)_\(date)_\(UUID().uuidString).pdf"
    }

    /// Recovers `accountGuid`/`date` from a filename `build` produced.
    /// Returns `nil` fields (never throws) for anything that doesn't
    /// parse -- a corrupt or unrelated file sitting in the same
    /// directory should never crash the Audits list, just show up with
    /// less detail.
    public static func parse(_ filename: String) -> (accountGuid: Guid?, date: String?) {
        let stem = (filename as NSString).deletingPathExtension
        let parts = stem.split(separator: "_", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return (nil, nil) }
        return (Guid(String(parts[0])), String(parts[1]))
    }
}

/// One persisted statement image on disk (today, always a source PDF
/// from "Process Statement with Local AI"), as `BookSession.statementFiles()`
/// finds it. `accountGuid`/`date` are only as reliable as
/// `StatementAuditFilename`'s own encoding -- `nil` if a file doesn't parse.
public struct StatementAuditFile: Sendable, Hashable, Identifiable {
    public let id: String
    public let url: URL
    public let accountGuid: Guid?
    public let date: String?

    public init(id: String, url: URL, accountGuid: Guid?, date: String?) {
        self.id = id
        self.url = url
        self.accountGuid = accountGuid
        self.date = date
    }
}

/// One row the Audits screen shows: a receipt photo attached to a posted
/// transaction (GnuCash's own "Associate File/Location"), or a persisted
/// statement image. A new, Saldima-only concept -- no desktop GnuCash
/// screen covers "every kept image in one place" -- so the merge/sort
/// rule lives here, in `SaldimaCore`, purely so it has a real unit test;
/// `AuditsView` itself is a thin SwiftUI wrapper around `auditEntries`.
public enum AuditEntry: Sendable, Hashable, Identifiable {
    case receipt(StoredTransaction)
    case statement(StatementAuditFile)

    public var id: String {
        switch self {
        case .receipt(let transaction): "receipt-\(transaction.guid.rawValue)"
        case .statement(let file): "statement-\(file.id)"
        }
    }

    /// Plain `yyyy-MM-dd`-comparable sort key -- `auditEntries` below
    /// sorts newest first by this.
    public var sortKey: String {
        switch self {
        case .receipt(let transaction): String(transaction.date.prefix(10))
        case .statement(let file): file.date ?? ""
        }
    }
}

/// Every receipt-bearing transaction and every persisted statement file,
/// merged and sorted newest first -- the Audits screen's whole model.
public func auditEntries(
    transactions: [StoredTransaction],
    statementFiles: [StatementAuditFile]
) -> [AuditEntry] {
    let receipts = transactions.filter { $0.docLink != nil }.map(AuditEntry.receipt)
    let statements = statementFiles.map(AuditEntry.statement)
    return (receipts + statements).sorted { $0.sortKey > $1.sortKey }
}
