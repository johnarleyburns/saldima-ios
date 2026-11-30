// SPDX-License-Identifier: AGPL-3.0-only

/// Maps `StatementExtractor.extractTransactions`'s output to `ImportRow`s
/// -- the fifth entry into `planImport`, alongside QIF/OFX/CSV and
/// SimpleFIN's live sync. `ImportStatementView`'s "Process Statement with
/// Local AI" is the sole caller, and only once the user has reviewed and
/// chosen to import; nothing here ever auto-commits.
///
/// Deliberately re-validates `date` and `amount` with the exact same
/// parsers every other importer uses (`parseImportDate`/`parseImportAmount`)
/// rather than trusting the model's own formatting -- the extraction
/// instructions ask the model to copy both fields verbatim from the
/// statement text, and this still never fabricates a row: anything that
/// doesn't parse is skipped with a warning, the same discipline
/// `parseQif`/`parseOfx`/`parseCsv` already use for a malformed record.
/// A non-empty `notes` field (the model flagging its own low-confidence
/// read of a row) becomes a warning too, without skipping the row --
/// unlike an unparseable date/amount, ambiguity alone isn't a reason to
/// drop a transaction the user still needs to see and can edit/exclude.
public func mapExtractedStatementTransactions(_ transactions: [ExtractedStatementTransaction]) -> ImportResult {
    var rows: [ImportRow] = []
    var warnings: [String] = [
        "Experimental: transactions extracted by on-device AI from a PDF statement. Review every row carefully before importing.",
    ]
    for (index, transaction) in transactions.enumerated() {
        let rowNumber = index + 1
        if !transaction.notes.isEmpty {
            warnings.append("row \(rowNumber): \(transaction.notes)")
        }
        guard let date = parseImportDate(transaction.date) else {
            warnings.append("row \(rowNumber): skipped (couldn't parse date \"\(transaction.date)\")")
            continue
        }
        guard let amount = parseImportAmount(transaction.amount) else {
            warnings.append("row \(rowNumber): skipped (couldn't parse amount \"\(transaction.amount)\")")
            continue
        }
        rows.append(ImportRow(date: date, amount: amount, payee: transaction.description))
    }
    return ImportResult(source: .localAI, rows: rows, warnings: warnings)
}
