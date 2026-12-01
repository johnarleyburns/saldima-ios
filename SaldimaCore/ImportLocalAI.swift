// SPDX-License-Identifier: AGPL-3.0-only

/// Maps `StatementExtractor.extractStatement`'s output to `ImportRow`s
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
///
/// `statementText` (the full statement's page texts, concatenated) and
/// `fallbackYear` back a second attempt at any date that doesn't parse
/// on its own: the model's `@Guide` asks it to copy a date exactly as
/// printed, which is sometimes a bare month/day with no year at all
/// (e.g. "09/05") -- `parseImportDate(_:inferringYearFrom:fallbackYear:)`
/// infers the missing year from the statement's own text rather than
/// dropping the row outright. `fallbackYear` has no default: this
/// portable module never reads the wall clock itself (`check-seams.sh`'s
/// guard) -- the caller (`ImportStatementView`, the one Apple-only app
/// target call site) injects "today"'s year explicitly.
public func mapExtractedStatementTransactions(
    _ transactions: [ExtractedStatementTransaction],
    statementText: String = "",
    fallbackYear: Int = 1970
) -> ImportResult {
    var rows: [ImportRow] = []
    var warnings: [String] = [
        "Experimental: transactions extracted by on-device AI from a PDF statement. Review every row carefully before importing.",
    ]
    for (index, transaction) in transactions.enumerated() {
        let rowNumber = index + 1
        if !transaction.notes.isEmpty {
            warnings.append("row \(rowNumber): \(transaction.notes)")
        }
        guard
            let date = parseImportDate(
                transaction.date, inferringYearFrom: statementText, fallbackYear: fallbackYear
            )
        else {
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
