// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

private func cents(_ rows: [ImportRow]) throws -> [String] {
    try rows.map { try $0.amount.formatted(fraction: 100) }
}

@Suite("On-device-AI-extracted statement mapping")
struct ImportLocalAITests {
    @Test("maps a clean extracted transaction, reusing the normal date/amount parsers")
    func mapsCleanTransaction() throws {
        let transaction = ExtractedStatementTransaction(date: "01/15/2024", description: "Grocery Store", amount: "-45.67")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.source == .localAI)
        #expect(result.rows.count == 1)
        let row = result.rows[0]
        #expect(row.date == "2024-01-15")
        #expect(try cents(result.rows) == ["-45.67"])
        #expect(row.payee == "Grocery Store")
        #expect(row.memo == "")
        #expect(row.category == "")
        #expect(row.splits.isEmpty)
    }

    @Test("always carries a leading experimental-review disclaimer warning")
    func alwaysWarnsExperimental() {
        let result = mapExtractedStatementTransactions([])
        #expect(result.source == .localAI)
        #expect(result.rows.isEmpty)
        #expect(result.warnings.count == 1)
        #expect(result.warnings[0].localizedCaseInsensitiveContains("experimental"))
    }

    @Test("skips a transaction with an unparseable date, with a warning, never fabricating a row")
    func skipsInvalidDate() {
        let transaction = ExtractedStatementTransaction(date: "not a date", description: "Mystery", amount: "10.00")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.isEmpty)
        #expect(result.warnings.contains { $0.contains("date") })
    }

    @Test("skips a transaction with an unparseable amount, with a warning, never fabricating a row")
    func skipsInvalidAmount() {
        let transaction = ExtractedStatementTransaction(date: "01/15/2024", description: "Mystery", amount: "not-a-number")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.isEmpty)
        #expect(result.warnings.contains { $0.contains("amount") })
    }

    @Test("surfaces the model's own notes field as a warning, without skipping the row")
    func surfacesNotes() throws {
        let transaction = ExtractedStatementTransaction(
            date: "01/15/2024", description: "Ambiguous Row", amount: "10.00", notes: "amount vs balance column unclear"
        )
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.count == 1)
        #expect(result.warnings.contains { $0.contains("amount vs balance column unclear") })
    }

    @Test("maps a mixed batch, skipping only the bad rows and preserving order")
    func mapsMixedBatch() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Good One", amount: "-20.00"),
            ExtractedStatementTransaction(date: "bad date", description: "Bad Date", amount: "5.00"),
            ExtractedStatementTransaction(date: "01/16/2024", description: "Good Two", amount: "15.00"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.map(\.payee) == ["Good One", "Good Two"])
    }

    @Test("maps both a deposit (positive) and a withdrawal (negative) from the same batch, neither direction dropped")
    func mapsBothDepositAndWithdrawal() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Paycheck Deposit", amount: "1500.00"),
            ExtractedStatementTransaction(date: "01/16/2024", description: "Grocery Withdrawal", amount: "-45.67"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.map(\.payee) == ["Paycheck Deposit", "Grocery Withdrawal"])
        #expect(try cents(result.rows) == ["1500.00", "-45.67"])
    }

    @Test("resolves a yearless date (e.g. '09/05') using the full statement text passed alongside the batch")
    func resolvesYearlessDateWithStatementContext() throws {
        let transaction = ExtractedStatementTransaction(date: "09/05", description: "No Year On This Row", amount: "10.00")
        let result = mapExtractedStatementTransactions(
            [transaction],
            statementText: "Account Statement -- Period Ending 09/30/2024",
            fallbackYear: 1999
        )
        #expect(result.rows.count == 1)
        #expect(result.rows[0].date == "2024-09-05")
    }

    @Test("falls back to the given fallback year for a yearless date when the statement text has none")
    func resolvesYearlessDateWithFallbackYear() throws {
        let transaction = ExtractedStatementTransaction(date: "09/05", description: "No Year Anywhere", amount: "10.00")
        let result = mapExtractedStatementTransactions([transaction], statementText: "", fallbackYear: 2031)
        #expect(result.rows.count == 1)
        #expect(result.rows[0].date == "2031-09-05")
    }

    @Test("carries page-level warnings (a failed page) ahead of per-row warnings")
    func carriesPageWarnings() {
        let result = mapExtractedStatementTransactions([], pageWarnings: ["page 3 of 5 couldn't be processed: too long"])
        #expect(result.warnings.contains("page 3 of 5 couldn't be processed: too long"))
    }

    @Test("maps a transaction whose date is a quote-wrapped full-year month-name string (the real reported bug)")
    func mapsQuoteWrappedMonthNameDate() throws {
        let transaction = ExtractedStatementTransaction(date: "\"Feb 15, 2026\"", description: "Quoted Date Row", amount: "10.00")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.count == 1)
        #expect(result.rows[0].date == "2026-02-15")
    }

    @Test("maps a transaction whose date is an unquoted full-year month-name string (e.g. the model's own documented 'Sep 15, 2024' example)")
    func mapsUnquotedMonthNameDate() throws {
        let transaction = ExtractedStatementTransaction(date: "Sep 15, 2024", description: "Month Name Row", amount: "10.00")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.count == 1)
        #expect(result.rows[0].date == "2024-09-15")
    }
}

/// Reproduces the real reported bug: every real transaction on the
/// owner's statement came through as TWO rows, a "+" and a "-" of the
/// same amount. Traced end to end: the `@Generable` schema has exactly
/// one signed `amount` field (not a separate direction classification
/// plus a signed amount -- that specific hypothesis is false, ruled out
/// by reading `LocalExtractedTransaction` in `OnDeviceStatementExtractor.swift`),
/// and `mapExtractedStatementTransactions` already mapped one
/// `ExtractedStatementTransaction` to exactly one `ImportRow` with no
/// row-doubling of its own. The real mechanism is upstream, in the
/// model's own output: PR #98's broadened instructions, asking the
/// model to extract "every deposit/credit AND every withdrawal/debit...
/// both directions equally and completely", has been observed on a real
/// statement to make the model emit one real transaction line item
/// *twice* -- once under each sign -- rather than ever dropping a
/// direction again. This suite locks in a conservative, testable
/// safety net for that artifact at the one portable layer that can
/// actually be tested without a physical device: two entries with the
/// same date, the same (trimmed, case-insensitive) description, and
/// exactly negated amounts collapse to one row (the first one seen),
/// with a warning -- never a blanket "same day/amount" dedup, which
/// would risk silently dropping a real reversal/refund pair.
@Suite("On-device-AI-extracted statement mapping: opposite-sign duplicate collapsing (the real double-emit bug)")
struct ImportLocalAIOppositeSignDuplicateTests {
    @Test("collapses a transaction the model double-emitted as both a deposit and a withdrawal of the same amount into a single row")
    func collapsesOppositeSignDuplicate() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Grocery Store", amount: "-45.67"),
            ExtractedStatementTransaction(date: "01/15/2024", description: "Grocery Store", amount: "45.67"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.count == 1)
        #expect(try cents(result.rows) == ["-45.67"])
        #expect(result.warnings.contains { $0.contains("duplicate") })
    }

    @Test("still collapses when the duplicate's description differs only by case or surrounding whitespace")
    func collapsesIgnoringCaseAndWhitespace() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "  Grocery Store  ", amount: "-45.67"),
            ExtractedStatementTransaction(date: "01/15/2024", description: "grocery store", amount: "45.67"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.count == 1)
    }

    @Test("never collapses two genuinely different transactions that merely share a date and amount magnitude but not description")
    func keepsDifferentDescriptionsEvenIfOppositeSignSameMagnitude() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Merchant Purchase", amount: "-45.67"),
            ExtractedStatementTransaction(date: "01/15/2024", description: "Merchant Refund", amount: "45.67"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.count == 2)
    }

    @Test("never collapses two rows sharing a date/description/magnitude when both have the SAME sign -- not the opposite-sign artifact")
    func keepsSameSignRows() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Coffee Shop", amount: "-5.00"),
            ExtractedStatementTransaction(date: "01/15/2024", description: "Coffee Shop", amount: "-5.00"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.count == 2)
    }

    @Test("only collapses the first opposite-sign match, keeping a third unrelated row untouched")
    func onlyCollapsesOneMatchKeepingOthers() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Grocery Store", amount: "-45.67"),
            ExtractedStatementTransaction(date: "01/16/2024", description: "Paycheck", amount: "1500.00"),
            ExtractedStatementTransaction(date: "01/15/2024", description: "Grocery Store", amount: "45.67"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.map(\.payee) == ["Grocery Store", "Paycheck"])
        #expect(try cents(result.rows) == ["-45.67", "1500.00"])
    }
}

/// Reproduces the real regression reported after PR #98: the owner's real
/// multi-page Bank of America statement used to come back *partially*
/// right (every page's own extraction succeeded, but the model's
/// instructions before #98 silently dropped every deposit -- a
/// content/prompt bug, not a failure). After #98 broadened those
/// instructions (both directions, plus two new header fields), the same
/// statement started failing outright instead -- the regression
/// `OnDeviceStatementExtractor`'s own doc comment traces to a *shared*
/// `LanguageModelSession` across every page (so the accumulated
/// transcript could exceed the on-device model's context window partway
/// through a real document) combined with the old code rethrowing on the
/// very first per-page failure, discarding every page already extracted.
///
/// `OnDeviceStatementExtractor` itself is Apple-only (`FoundationModels`)
/// and cannot run outside a physical device, so it has no automated
/// coverage here (consistent with this repo's own documented limit for
/// that file). What *is* portable, and what this suite locks in for
/// real, is the merge policy any caller of it must follow:
/// `aggregateExtractedStatementPages` must keep every page that
/// succeeded and only ever treat a failure as fatal when literally
/// nothing else came back -- never let one bad page erase the others
/// again.
@Suite("On-device statement page aggregation (the real #98 regression)")
struct ExtractedStatementPageAggregationTests {
    private func page(
        _ transactions: [ExtractedStatementTransaction], date: String? = nil, beginning: String? = nil, balance: String? = nil
    ) -> ExtractedStatementPageOutcome {
        .success(statementDate: date, beginningBalance: beginning, endingBalance: balance, transactions: transactions)
    }

    private func failedPage(_ pageNumber: Int, of totalPages: Int, error: StatementExtractorError = .statementTooLong) -> ExtractedStatementPageOutcome {
        .failure(pageNumber: pageNumber, totalPages: totalPages, error: error)
    }

    @Test("merges every successful page's transactions in order, first non-empty date/balance wins")
    func mergesAllSuccessfulPages() throws {
        let outcomes: [ExtractedStatementPageOutcome] = [
            page(
                [ExtractedStatementTransaction(date: "01/01/2024", description: "Row 1", amount: "-5.00")],
                date: "01/31/2024", beginning: "1000.00"
            ),
            page([ExtractedStatementTransaction(date: "01/02/2024", description: "Row 2", amount: "10.00")], balance: "1234.56"),
        ]
        let result = try aggregateExtractedStatementPages(outcomes)
        #expect(result.transactions.map(\.description) == ["Row 1", "Row 2"])
        #expect(result.statementDate == "01/31/2024")
        #expect(result.beginningBalance == "1000.00")
        #expect(result.endingBalance == "1234.56")
        #expect(result.warnings.isEmpty)
    }

    @Test("merges beginning balance the same way as statement date/ending balance: first non-empty page wins")
    func mergesBeginningBalanceFirstNonEmptyWins() throws {
        let outcomes: [ExtractedStatementPageOutcome] = [
            page([], beginning: nil),
            page([], beginning: "2500.00"),
            page([], beginning: "9999.99"),
        ]
        let result = try aggregateExtractedStatementPages(outcomes)
        #expect(result.beginningBalance == "2500.00")
    }

    @Test(
        "the real bug this fixes: one failed page (of several) no longer erases the pages that already succeeded"
    )
    func onePageFailingKeepsTheRest() throws {
        let outcomes: [ExtractedStatementPageOutcome] = [
            page([ExtractedStatementTransaction(date: "01/01/2024", description: "Page 1 row", amount: "-5.00")]),
            failedPage(2, of: 3),
            page([ExtractedStatementTransaction(date: "01/03/2024", description: "Page 3 row", amount: "20.00")]),
        ]
        let result = try aggregateExtractedStatementPages(outcomes)
        // Before the fix, the old code rethrew on the very first failure
        // and these two successful pages' rows would never have reached
        // here at all.
        #expect(result.transactions.map(\.description) == ["Page 1 row", "Page 3 row"])
        #expect(result.warnings.count == 1)
        #expect(result.warnings[0].contains("page 2 of 3"))
        #expect(result.warnings[0].contains("too much text"))
    }

    @Test("throws the real, specific error only when every single page failed -- nothing at all to show")
    func throwsOnlyWhenEveryPageFailed() {
        let outcomes: [ExtractedStatementPageOutcome] = [
            failedPage(1, of: 2, error: .statementTooLong),
            failedPage(2, of: 2, error: .extractionFailed("decoding failure")),
        ]
        #expect(throws: StatementExtractorError.statementTooLong) {
            try aggregateExtractedStatementPages(outcomes)
        }
    }

    @Test("an empty page list (a blank statement) succeeds with nothing to show, never throws")
    func emptyOutcomesNeverThrows() throws {
        let result = try aggregateExtractedStatementPages([])
        #expect(result.transactions.isEmpty)
        #expect(result.warnings.isEmpty)
    }
}

/// The real regression this fixes, reported fresh on the owner's real
/// Bank of America statement *after* #99's per-page-fresh-session fix
/// already shipped: "Model context size exceeded" on page 2. Each page
/// already gets its own fresh `LanguageModelSession` (so no accumulated
/// transcript from earlier pages can be the cause -- that was #99's own
/// fix), which means the failure this time is real: that one page's own
/// text, alone, is still too dense for the on-device model's small
/// context window. `OnDeviceStatementExtractor` (Apple-only,
/// `FoundationModels`, no automated coverage -- same documented limit as
/// the rest of that file) now retries a chunk that throws
/// `.statementTooLong` by splitting it in half and extracting each half
/// separately, recursing until it fits or there's nothing left to split.
/// `splitPageTextInHalf` and `mergePageChunkOutcomes` are the two pure,
/// portable pieces of that retry loop, and this is what's actually
/// tested without a physical device.
@Suite("Single-page split-and-retry fallback (splitPageTextInHalf, mergePageChunkOutcomes)")
struct PageSplitAndRetryTests {
    @Test("splits a multi-line block roughly in half by line, never cutting a line in two")
    func splitsRoughlyInHalf() throws {
        let text = "line1\nline2\nline3\nline4"
        let (first, second) = try #require(splitPageTextInHalf(text))
        #expect(first == "line1\nline2")
        #expect(second == "line3\nline4")
    }

    @Test("an odd number of lines splits with the extra line in the second half")
    func oddLineCountSplits() throws {
        let text = "line1\nline2\nline3"
        let (first, second) = try #require(splitPageTextInHalf(text))
        #expect(first == "line1")
        #expect(second == "line2\nline3")
    }

    @Test("rejoining the two halves with a newline reconstructs the original text exactly")
    func halvesReconstructTheOriginal() throws {
        let text = "Previous Balance 100.00\n01/02 Coffee Shop -5.00\n01/03 Paycheck 1500.00\n01/04 Rent -900.00\n"
        let (first, second) = try #require(splitPageTextInHalf(text))
        #expect(first + "\n" + second == text)
    }

    @Test("a single line can't be split any further -- returns nil so the recursive caller stops")
    func singleLineReturnsNil() {
        #expect(splitPageTextInHalf("just one line, no newline at all") == nil)
    }

    @Test("empty text can't be split either")
    func emptyTextReturnsNil() {
        #expect(splitPageTextInHalf("") == nil)
    }

    private func success(
        _ transactions: [ExtractedStatementTransaction], date: String? = nil, beginning: String? = nil, balance: String? = nil
    ) -> ExtractedStatementPageOutcome {
        .success(statementDate: date, beginningBalance: beginning, endingBalance: balance, transactions: transactions)
    }

    private func failure(_ error: StatementExtractorError = .statementTooLong) -> ExtractedStatementPageOutcome {
        .failure(pageNumber: 2, totalPages: 5, error: error)
    }

    @Test("merges two successful chunks of the same page, concatenating their transactions in order")
    func mergesTwoSuccessfulChunks() throws {
        let first = success(
            [ExtractedStatementTransaction(date: "01/02/2024", description: "First half row", amount: "-5.00")],
            date: "01/31/2024", beginning: "1000.00"
        )
        let second = success([ExtractedStatementTransaction(date: "01/03/2024", description: "Second half row", amount: "10.00")], balance: "1234.56")
        let merged = mergePageChunkOutcomes(first, second, pageNumber: 2, totalPages: 5)
        guard case .success(let date, let beginning, let balance, let transactions) = merged else {
            Issue.record("expected a merged success")
            return
        }
        #expect(transactions.map(\.description) == ["First half row", "Second half row"])
        #expect(date == "01/31/2024")
        #expect(beginning == "1000.00")
        #expect(balance == "1234.56")
    }

    @Test("when only one chunk succeeds, the merge keeps that chunk's own result -- the other half's failure never erases it")
    func oneChunkSucceedingWins() throws {
        let merged = mergePageChunkOutcomes(
            success([ExtractedStatementTransaction(date: "01/02/2024", description: "Only row", amount: "-5.00")]),
            failure(),
            pageNumber: 2, totalPages: 5
        )
        guard case .success(_, _, _, let transactions) = merged else {
            Issue.record("expected the successful chunk to win")
            return
        }
        #expect(transactions.map(\.description) == ["Only row"])
    }

    @Test("when both chunks fail, the merge reports the page itself as failed")
    func bothChunksFailingFails() {
        let merged = mergePageChunkOutcomes(failure(.statementTooLong), failure(.extractionFailed("boom")), pageNumber: 2, totalPages: 5)
        guard case .failure(let pageNumber, let totalPages, _) = merged else {
            Issue.record("expected a failure")
            return
        }
        #expect(pageNumber == 2)
        #expect(totalPages == 5)
    }
}

/// The owner's own explicit instruction: a page flagged "no transactions"
/// (the review screen's "No transactions on first/last page" checkboxes,
/// both checked by default) must never contribute a transaction row, even
/// if the on-device model's raw output -- despite its own narrower prompt
/// for that page -- still reports something that looks like one (a
/// statement's balance-summary lines are exactly the kind of text that
/// gets misparsed this way, the real bug being fixed). This is the one
/// portable, CI-testable half of that guarantee: `stripTransactionsIfMetadataOnly`
/// unconditionally drops `transactions` from a metadata-only page's
/// outcome, regardless of what's in it, so the guarantee never depends on
/// the model actually obeying its prompt (the other half -- the narrower
/// prompt itself -- lives in `OnDeviceStatementExtractor`, which is
/// Apple-only and has no automated coverage, consistent with this repo's
/// own documented limit for that file).
@Suite("stripTransactionsIfMetadataOnly: the 'no transactions on this page' guarantee")
struct StripTransactionsIfMetadataOnlyTests {
    @Test("strips every transaction from a metadata-only page, even balance-summary text misparsed as one")
    func stripsTransactionsWhenMetadataOnly() {
        let misparsed = ExtractedStatementTransaction(date: "01/31/2024", description: "Previous Balance", amount: "1000.00")
        let outcome = ExtractedStatementPageOutcome.success(
            statementDate: "01/31/2024", beginningBalance: "1000.00", endingBalance: "1234.56", transactions: [misparsed]
        )
        let stripped = stripTransactionsIfMetadataOnly(outcome, metadataOnly: true)
        guard case .success(let date, let beginning, let ending, let transactions) = stripped else {
            Issue.record("expected a success outcome")
            return
        }
        #expect(transactions.isEmpty)
        // Statement-level fields survive the strip untouched.
        #expect(date == "01/31/2024")
        #expect(beginning == "1000.00")
        #expect(ending == "1234.56")
    }

    @Test("leaves a non-metadata-only page's transactions untouched")
    func leavesNormalPageUntouched() {
        let row = ExtractedStatementTransaction(date: "01/02/2024", description: "Coffee Shop", amount: "-5.00")
        let outcome = ExtractedStatementPageOutcome.success(
            statementDate: nil, beginningBalance: nil, endingBalance: nil, transactions: [row]
        )
        let result = stripTransactionsIfMetadataOnly(outcome, metadataOnly: false)
        guard case .success(_, _, _, let transactions) = result else {
            Issue.record("expected a success outcome")
            return
        }
        #expect(transactions == [row])
    }

    @Test("a metadata-only page with no transactions to begin with is unaffected")
    func noOpWhenAlreadyEmpty() {
        let outcome = ExtractedStatementPageOutcome.success(
            statementDate: "01/31/2024", beginningBalance: nil, endingBalance: "1234.56", transactions: []
        )
        let result = stripTransactionsIfMetadataOnly(outcome, metadataOnly: true)
        guard case .success(let date, _, let ending, let transactions) = result else {
            Issue.record("expected a success outcome")
            return
        }
        #expect(transactions.isEmpty)
        #expect(date == "01/31/2024")
        #expect(ending == "1234.56")
    }

    @Test("a failed page passes through untouched regardless of the flag -- there's nothing to strip")
    func failurePassesThroughUntouched() {
        let outcome = ExtractedStatementPageOutcome.failure(pageNumber: 1, totalPages: 3, error: .statementTooLong)
        let result = stripTransactionsIfMetadataOnly(outcome, metadataOnly: true)
        guard case .failure(let pageNumber, let totalPages, let error) = result else {
            Issue.record("expected a failure outcome")
            return
        }
        #expect(pageNumber == 1)
        #expect(totalPages == 3)
        #expect(error == .statementTooLong)
    }
}
