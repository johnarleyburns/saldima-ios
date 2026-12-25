// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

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
/// One successfully-parsed row, kept separate from `ImportRow` itself so
/// the opposite-sign-duplicate pass below (which needs the original row
/// number for its warning) can run after parsing but before `ImportRow`
/// construction.
private struct ParsedLocalAIRow {
    let rowNumber: Int
    let date: String
    let amount: Money
    let payee: String
}

/// The normalised key the opposite-sign-duplicate pass compares --
/// trimmed and case-folded, since the model re-emitting the same row
/// has no reason to alter its own description's case or whitespace, but
/// also no guarantee it reproduces either exactly.
private func normalizedPayeeKey(_ payee: String) -> String {
    payee.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

public func mapExtractedStatementTransactions(
    _ transactions: [ExtractedStatementTransaction],
    statementText: String = "",
    fallbackYear: Int = 1970,
    pageWarnings: [String] = []
) -> ImportResult {
    var warnings: [String] = [
        "Experimental: transactions extracted by on-device AI from a PDF statement. Review every row carefully before importing.",
    ]
    warnings.append(contentsOf: pageWarnings)

    var parsedRows: [ParsedLocalAIRow] = []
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
        parsedRows.append(ParsedLocalAIRow(rowNumber: rowNumber, date: date, amount: amount, payee: transaction.description))
    }

    // The real reported bug: every real transaction came through as TWO
    // rows, a "+" and a "-" of the same amount. Traced end to end: the
    // `@Generable` schema has exactly one signed `amount` field, never a
    // separate direction classification alongside it, and this function
    // already mapped one extracted transaction to exactly one `ImportRow`
    // with no doubling of its own -- so the duplication happens upstream,
    // in the model's own output. PR #98's broadened instructions (asking
    // the model to extract "every deposit/credit AND every
    // withdrawal/debit... both directions equally and completely", to
    // fix a *different*, real bug -- deposits being silently dropped
    // entirely) has been observed on a real statement to make the model
    // report one real transaction line item twice, once under each sign,
    // rather than ever dropping a direction again.
    //
    // A later row is treated as that artifact -- and dropped, with a
    // warning -- only when it shares an earlier row's date and
    // (trimmed, case-folded) description *and* its amount is the exact
    // negation of that earlier row's. This is deliberately narrow: a
    // blanket "same day, same magnitude" rule would risk silently
    // dropping a real reversal/refund pair, which legitimately can share
    // a date and an equal-but-opposite amount under a *different*
    // description. Requiring the description to match too is what makes
    // this safe to apply unconditionally rather than just flagging it
    // for the owner to decide.
    var rows: [ImportRow] = []
    var alreadyCollapsed: Set<Int> = []
    for i in parsedRows.indices {
        guard !alreadyCollapsed.contains(i) else { continue }
        let row = parsedRows[i]
        if let j = ((i + 1)..<parsedRows.count).first(where: { candidate in
            !alreadyCollapsed.contains(candidate)
                && parsedRows[candidate].date == row.date
                && normalizedPayeeKey(parsedRows[candidate].payee) == normalizedPayeeKey(row.payee)
                && parsedRows[candidate].amount == row.amount.negated()
        }) {
            alreadyCollapsed.insert(j)
            warnings.append(
                "row \(parsedRows[j].rowNumber): skipped (duplicate of row \(row.rowNumber) -- "
                    + "same transaction extracted with the opposite sign)"
            )
        }
        rows.append(ImportRow(date: row.date, amount: row.amount, payee: row.payee))
    }

    return ImportResult(source: .localAI, rows: rows, warnings: warnings)
}

/// One page's own on-device extraction attempt, as a plain portable
/// value -- never `FoundationModels` types -- so the merge policy in
/// `aggregateExtractedStatementPages` below can be unit-tested on Linux
/// without a physical Apple Intelligence device. `OnDeviceStatementExtractor`
/// (the sole Apple-only caller, `Saldima/Features/Reconcile/`) runs its
/// per-page `LanguageModelSession.respond` call, converts whatever
/// happened into one of these, and hands the full list to
/// `aggregateExtractedStatementPages`.
public enum ExtractedStatementPageOutcome: Sendable {
    case success(
        statementDate: String?, beginningBalance: String?, endingBalance: String?,
        transactions: [ExtractedStatementTransaction]
    )
    case failure(pageNumber: Int, totalPages: Int, error: StatementExtractorError)
}

/// Defense-in-depth for the "No transactions on first/last page" review
/// checkboxes (`ImportStatementView`): even though a metadata-only page
/// also gets its own narrower extraction prompt
/// (`OnDeviceStatementExtractor`'s `metadataOnlyInstructions`) asking the
/// model to never report transaction rows for it, this still strips
/// `transactions` from a metadata-only page's outcome unconditionally --
/// so the guarantee the owner asked for ("we ONLY look for beginning
/// balance / ending balance / statement date... and DO NOT try to import
/// balances as transactions like we do now") never depends on the model
/// actually obeying that prompt. A statement's balance-summary lines are
/// exactly the kind of text that gets misparsed as a transaction row,
/// which is the real bug this closes. Statement-level fields
/// (date/beginning/ending balance) are always kept, on every page,
/// regardless of this flag -- only `transactions` is ever affected. A
/// `.failure` outcome passes through untouched; there's nothing to strip.
public func stripTransactionsIfMetadataOnly(
    _ outcome: ExtractedStatementPageOutcome, metadataOnly: Bool
) -> ExtractedStatementPageOutcome {
    guard metadataOnly,
          case .success(let date, let beginning, let ending, let transactions) = outcome,
          !transactions.isEmpty
    else {
        return outcome
    }
    return .success(statementDate: date, beginningBalance: beginning, endingBalance: ending, transactions: [])
}

/// Combines every page's own extraction outcome into one
/// `ExtractedStatement`: every page that succeeded is kept (the first
/// non-empty statement date/ending balance wins, in page order) and a
/// page that failed becomes a warning rather than erasing the pages
/// that worked. Only throws when *every* page attempted failed, so
/// there would otherwise be nothing at all to show.
///
/// This restores (and improves on) the behaviour before PR #98: a real
/// multi-page statement used to come back with only some of its rows
/// (deposits silently dropped, a prompt-level bug #98 fixed) but never
/// errored outright, because each page's own extraction always
/// *succeeded* -- it just under-reported. #98's broader extraction
/// instructions made the model's own per-page output far larger (every
/// row in both directions, plus two new header fields), and
/// `OnDeviceStatementExtractor` reused one `LanguageModelSession`
/// across the whole loop, so the session's accumulated transcript
/// (every prior page's prompt *and* response, carried into every next
/// call) could now run past the on-device model's own small context
/// window partway through a real multi-page document -- and because the
/// old code rethrew on the very first per-page failure, that single
/// failure discarded every page already extracted, turning a partial
/// success into a total one. The real fix has two parts: each page now
/// gets its own fresh session (bounding a single call's context to just
/// that one page, regardless of how many pages came before --
/// see `OnDeviceStatementExtractor`), and this function makes sure one
/// remaining failure (whatever its cause) can never again erase pages
/// that already succeeded.
public func aggregateExtractedStatementPages(
    _ outcomes: [ExtractedStatementPageOutcome]
) throws -> ExtractedStatement {
    var transactions: [ExtractedStatementTransaction] = []
    var statementDate: String?
    var beginningBalance: String?
    var endingBalance: String?
    var warnings: [String] = []
    var succeededAny = false
    var firstFailure: StatementExtractorError?

    for outcome in outcomes {
        switch outcome {
        case .success(let date, let beginning, let ending, let pageTransactions):
            succeededAny = true
            transactions.append(contentsOf: pageTransactions)
            if statementDate == nil, let date, !date.isEmpty {
                statementDate = date
            }
            if beginningBalance == nil, let beginning, !beginning.isEmpty {
                beginningBalance = beginning
            }
            if endingBalance == nil, let ending, !ending.isEmpty {
                endingBalance = ending
            }
        case .failure(let pageNumber, let totalPages, let error):
            if firstFailure == nil { firstFailure = error }
            let reason = error.errorDescription ?? "an unknown error"
            warnings.append("page \(pageNumber) of \(totalPages) couldn't be processed: \(reason)")
        }
    }

    guard succeededAny || outcomes.isEmpty else {
        throw firstFailure ?? StatementExtractorError.extractionFailed("an unknown error")
    }

    return ExtractedStatement(
        statementDate: statementDate, beginningBalance: beginningBalance, endingBalance: endingBalance,
        transactions: transactions, warnings: warnings
    )
}

/// Splits one page's extracted text roughly in half by line, never
/// cutting a line itself in two. This is `OnDeviceStatementExtractor`'s
/// fallback (the Apple-only, `FoundationModels`-backed caller, with no
/// automated coverage of its own) for the real regression reported
/// *after* #99's one-fresh-session-per-page fix already shipped: "Model
/// context size exceeded" on page 2 of a real Bank of America statement.
/// Each page already gets its own fresh `LanguageModelSession`, so no
/// accumulated transcript from an earlier page can be the cause this
/// time -- the failure means that one page's own text, alone, is still
/// too dense for the on-device model's small context window. Retrying a
/// `.statementTooLong` chunk with two smaller ones (recursively, via
/// this function) is the real fix; splitting by line keeps each half a
/// plausible, independently-readable slice of the statement rather than
/// an arbitrary character cut that could sever a date or amount
/// mid-token. Returns `nil` when `text` can't be split any further
/// (zero or one line), so the recursive caller knows to stop and just
/// report that one irreducible chunk's own failure.
public func splitPageTextInHalf(_ text: String) -> (String, String)? {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    guard lines.count > 1 else { return nil }
    let mid = lines.count / 2
    let first = lines[..<mid].joined(separator: "\n")
    let second = lines[mid...].joined(separator: "\n")
    return (first, second)
}

/// Merges two chunk-level extraction outcomes of the *same* original PDF
/// page -- produced by `OnDeviceStatementExtractor` recursing on
/// `splitPageTextInHalf` after a `.statementTooLong` failure -- into one
/// outcome for that page. Follows the same merge policy
/// `aggregateExtractedStatementPages` already uses across whole pages:
/// every chunk that succeeded is kept (transactions concatenated in
/// order, first non-empty statement date/ending balance wins), and the
/// page is only reported as failed when *neither* chunk came back with
/// anything.
public func mergePageChunkOutcomes(
    _ first: ExtractedStatementPageOutcome,
    _ second: ExtractedStatementPageOutcome,
    pageNumber: Int,
    totalPages: Int
) -> ExtractedStatementPageOutcome {
    switch (first, second) {
    case (.failure(_, _, let error), .failure):
        return .failure(pageNumber: pageNumber, totalPages: totalPages, error: error)
    case (.success(let date, let beginning, let ending, let transactions), .failure):
        return .success(statementDate: date, beginningBalance: beginning, endingBalance: ending, transactions: transactions)
    case (.failure, .success(let date, let beginning, let ending, let transactions)):
        return .success(statementDate: date, beginningBalance: beginning, endingBalance: ending, transactions: transactions)
    case (.success(let date1, let beginning1, let ending1, let tx1), .success(let date2, let beginning2, let ending2, let tx2)):
        return .success(
            statementDate: (date1?.isEmpty == false) ? date1 : date2,
            beginningBalance: (beginning1?.isEmpty == false) ? beginning1 : beginning2,
            endingBalance: (ending1?.isEmpty == false) ? ending1 : ending2,
            transactions: tx1 + tx2
        )
    }
}
