// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// Maps a SimpleFIN account's transactions (`BankLinkService.fetchAccounts`)
/// to `ImportRow`s, the fourth and last entry into `planImport` alongside
/// the QIF/OFX/CSV file parsers -- the only one that never reads a file.
/// `ImportStatementView`'s "Sync now" is the sole caller, and only from a
/// user tap; there is no background sync of any kind (see
/// `BankLinkService.swift`).
///
/// `posted == 0` means still pending in SimpleFIN's own protocol. Pending
/// rows are skipped without a warning: unlike a malformed QIF/OFX/CSV
/// record, a pending transaction isn't a problem to flag -- it's an
/// everyday state that resolves itself (and gets synced) once the bank
/// posts it. An unparseable `amount` string *is* a real problem, so that
/// case is skipped with a warning, the same way the other importers report
/// a skipped record.
///
/// `amount` is SimpleFIN's own signed decimal string, positive = deposit --
/// already `ImportRow.amount`'s documented convention -- so it's parsed
/// directly with `parseImportAmount` and never sign-flipped.
public func mapSimplefinTransactions(_ transactions: [SimplefinTransaction]) -> ImportResult {
    var rows: [ImportRow] = []
    var warnings: [String] = []
    for transaction in transactions {
        guard transaction.posted != 0 else { continue }
        guard let amount = parseImportAmount(transaction.amount) else {
            warnings.append("transaction \(transaction.id): skipped (invalid amount \"\(transaction.amount)\")")
            continue
        }
        rows.append(
            ImportRow(
                date: simplefinPostedDate(transaction.posted),
                amount: amount,
                payee: transaction.description,
                reference: transaction.id
            )
        )
    }
    return ImportResult(source: .liveSync, rows: rows, warnings: warnings)
}

/// `posted` is Unix seconds (UTC by definition); converted with a fixed,
/// explicit UTC `Calendar` rather than the device's own calendar/time zone,
/// so the same instant always maps to the same calendar day regardless of
/// where the phone is set. This reads a *given* timestamp, never the wall
/// clock, so it stays exempt from the seam guard's check for a bare,
/// argument-less construction of the current moment, and needs no
/// `Clock` injection.
private func simplefinPostedDate(_ posted: Int64) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let components = calendar.dateComponents(
        [.year, .month, .day],
        from: Date(timeIntervalSince1970: TimeInterval(posted))
    )
    return String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
}
