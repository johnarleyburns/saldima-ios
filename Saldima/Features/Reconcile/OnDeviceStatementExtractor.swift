// SPDX-License-Identifier: AGPL-3.0-only
import FoundationModels

import SaldimaCore

/// Wraps Apple's on-device Foundation Models framework
/// (`SystemLanguageModel`, `LanguageModelSession`, `@Generable`/`@Guide`
/// guided generation) as a `StatementExtractor`. The only file in this
/// app that imports `FoundationModels`.
///
/// Ported from branch `experiment/foundation-models-pdf-extraction`'s
/// feasibility spike -- the `@Generable` schema, the extraction
/// instructions and the `session.respond(generating:)` call shape below
/// are that experiment's, carried over for real rather than re-derived.
/// That same experiment is also the reason this can never be verified in
/// CI: its README documents that `SystemLanguageModel.default.availability`
/// reported `.unavailable(.deviceNotEligible)` on every GitHub-hosted
/// macOS runner tried (including an xlarge one), because those runners
/// are virtualized Apple Silicon, and Apple Intelligence's eligibility
/// check appears to require a real physical device. A physical iPhone
/// with Apple Intelligence already enabled is the only way to find out
/// what this actually extracts from a real statement.
public struct OnDeviceStatementExtractor: StatementExtractor {
    public init() {}

    public func availability() -> StatementExtractorAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.deviceNotEligible):
            return .unavailable(.deviceNotEligible)
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable(.appleIntelligenceNotEnabled)
        case .unavailable(.modelNotReady):
            return .unavailable(.modelNotReady)
        case .unavailable(let other):
            // Forward-compatible with a reason this app doesn't know
            // about yet, rather than a non-exhaustive-switch compile
            // error against a non-frozen SDK enum.
            return .unavailable(.other(String(describing: other)))
        }
    }

    /// Shared verbatim across every page's own fresh `LanguageModelSession`
    /// (see `extractStatement` below) -- this is static instruction text,
    /// never per-page content, so handing it to every session costs
    /// nothing extra.
    private static let instructions = """
        You are extracting transaction line items from a page of a bank or \
        credit-card statement's raw text, as extracted by a PDF text layer. \
        The text may have columns in an unexpected order, wrapped multi-line \
        descriptions, and mixed date formats. Extract every real transaction \
        line item you can find on this page -- every deposit/credit AND every \
        withdrawal/debit. Statements commonly print deposits and withdrawals \
        in two separate columns (e.g. "Deposits/Credits" and "Withdrawals/Debits"), \
        or use a sign or parentheses to tell them apart; extract both directions \
        equally and completely -- never extract only the negative-signed column \
        and skip every positive one, or vice versa. Do not extract header summary \
        figures (like "Previous Balance" or "New Balance") as if they were \
        transactions -- report those in the dedicated fields below instead, \
        never as a transaction row -- and do not confuse a running-balance \
        column (a separate, usually monotonically changing total printed \
        alongside each row) with the transaction's own amount. Also report \
        this page's statement date (its closing/ending date, if printed), \
        its beginning/previous balance (labeled "Previous Balance" or \
        "Beginning Balance"), and its ending/closing balance (labeled "New \
        Balance" or "Ending Balance"), if any of these appear on this page; \
        leave each as an empty string otherwise.
        """

    /// The owner's own explicit instruction: the review screen's "No
    /// transactions on first/last page" checkboxes (both checked by
    /// default) mark a page -- almost always a cover or summary page --
    /// where only this page's own statement date/beginning balance/
    /// ending balance should ever be reported, and transaction line
    /// items should never be extracted at all, "so for the first page we
    /// ONLY look for beginning balance / ending balance / statement date
    /// and DO NOT try to import balances as transactions like we do
    /// now." A page's own balance-summary lines ("Previous Balance ...",
    /// "New Balance ...") are exactly the text the normal `instructions`
    /// above can still misparse as a transaction row; asking a
    /// dedicated, narrower prompt for exactly this page removes the
    /// ambiguity at the source, though `extractStatement`'s own
    /// `stripTransactionsIfMetadataOnly` call (`SaldimaCore/ImportLocalAI.swift`)
    /// is what actually *guarantees* no transaction ever survives for
    /// this page, regardless of whether the model follows this prompt.
    private static let metadataOnlyInstructions = """
        You are reading one page of a bank or credit-card statement's raw \
        text, as extracted by a PDF text layer. This page is a cover or \
        summary page. Do NOT extract any transaction line items from it, \
        even if something on the page resembles a transaction row (e.g. a \
        balance-summary line) -- always return an empty list of \
        transactions for this page. Only report this page's statement date \
        (its closing/ending date, if printed), its beginning/previous \
        balance (labeled "Previous Balance" or "Beginning Balance"), and \
        its ending/closing balance (labeled "New Balance" or "Ending \
        Balance"), each as an empty string if this page doesn't show it.
        """

    public func extractStatement(
        fromPageTexts pageTexts: [String], metadataOnlyPages: Set<Int>
    ) -> AsyncThrowingStream<StatementExtractionUpdate, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard case .available = availability() else {
                        let reason: StatementExtractorUnavailableReason
                        if case .unavailable(let unavailableReason) = availability() {
                            reason = unavailableReason
                        } else {
                            reason = .other("unknown")
                        }
                        throw StatementExtractorError.notAvailable(reason)
                    }

                    // One non-blank page per outcome; blank pages are
                    // skipped entirely (never sent to the model, never
                    // counted toward "every page failed" below, and
                    // never given their own progress update), exactly
                    // as before. Each kept page carries its *original*
                    // index into `pageTexts` alongside its text, so
                    // `metadataOnlyPages` (also indexed against the
                    // original, pre-filtering `pageTexts`) still lines
                    // up correctly even when an earlier blank page was
                    // dropped.
                    let nonBlankPages: [(originalIndex: Int, text: String)] = pageTexts.enumerated()
                        .filter { !$0.element.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        .map { (originalIndex: $0.offset, text: $0.element) }

                    var outcomes: [ExtractedStatementPageOutcome] = []
                    var transactionsSoFar = 0
                    for (index, page) in nonBlankPages.enumerated() {
                        let pageText = page.text
                        let isMetadataOnly = metadataOnlyPages.contains(page.originalIndex)
                        // A *fresh* session per page -- never one session
                        // reused across the whole loop. Apple's on-device
                        // model has a small, fixed context window, and a
                        // `LanguageModelSession` accumulates every turn's
                        // prompt *and* response into its own transcript,
                        // which is replayed into every subsequent call on
                        // that same session. A real multi-page statement
                        // regressed from "silently drops every deposit"
                        // (the bug #98 fixed) to "fails outright" the
                        // moment #98's broader extraction instructions
                        // asked the model to extract roughly twice as
                        // much per page (every row in both directions,
                        // plus two new header fields): the bigger per-page
                        // responses used up the *shared* session's
                        // accumulated context budget faster, and a later
                        // page in a real statement started tripping
                        // `LanguageModelSession.GenerationError.exceededContextWindowSize`
                        // -- even though that one page's own text was well
                        // within the window on its own. Each page is
                        // already independent extraction work (the loop's
                        // whole reason for existing); giving each one its
                        // own session makes that actually true, instead
                        // of silently carrying every earlier page forward.
                        //
                        // That #99 fix wasn't the end of the story: real
                        // re-testing on the same Bank of America statement
                        // hit "Model context size exceeded" again, this
                        // time on page 2 specifically. With a fresh
                        // session per page already in place, no
                        // accumulated transcript from an earlier page can
                        // be the cause -- the new failure is real: page
                        // 2's own text (a dense page of nothing but
                        // transaction rows, no header/footer eating into
                        // it like page 1 usually has) is, alone, still
                        // too much for the on-device model's small
                        // context window. `extractPageOutcome` below
                        // retries that case by splitting the page's text
                        // in half and extracting each half separately,
                        // recursing until every chunk fits or there's
                        // nothing smaller left to try.
                        let outcome = await extractPageOutcome(
                            pageText, pageNumber: index + 1, totalPages: nonBlankPages.count, metadataOnly: isMetadataOnly
                        )
                        if case .success(_, _, _, let pageTransactions) = outcome {
                            transactionsSoFar += pageTransactions.count
                        }
                        outcomes.append(outcome)
                        continuation.yield(.progress(.pageCompleted(
                            pageNumber: index + 1, totalPages: nonBlankPages.count, transactionsSoFar: transactionsSoFar
                        )))
                    }
                    // A single page's failure (whatever the reason) no
                    // longer erases pages that already succeeded -- only
                    // every page failing throws. See
                    // `aggregateExtractedStatementPages`'s own doc comment
                    // (`SaldimaCore/ImportLocalAI.swift`) for the full
                    // story and its unit tests.
                    let result = try aggregateExtractedStatementPages(outcomes)
                    continuation.yield(.finished(result))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Translates whatever `LanguageModelSession.respond` threw into
    /// the portable `StatementExtractorError` this app actually knows
    /// how to explain to the owner. `exceededContextWindowSize` gets
    /// its own specific, actionable case (`.statementTooLong`) rather
    /// than falling into the generic catch-all -- this is the one SDK
    /// failure this extractor's own design (one page's text per model
    /// call) should realistically ever hit on a real statement, now
    /// that each page gets its own fresh session above.
    private static func classify(_ error: Error) -> StatementExtractorError {
        if let generationError = error as? LanguageModelSession.GenerationError,
           case .exceededContextWindowSize = generationError {
            return .statementTooLong
        }
        return .extractionFailed(error.localizedDescription)
    }

    /// Never split a chunk more than this many times -- a bottomless
    /// recursion guard, not a figure tuned against any real statement.
    /// `splitPageTextInHalf` already stops on its own once a chunk is
    /// down to a single line, so this only matters for a pathological
    /// page with thousands of very short lines; four halvings takes a
    /// whole page down to a sixteenth of itself, which is already far
    /// smaller than any real statement page's own text.
    private static let maxPageSplitDepth = 4

    /// Extracts one PDF page's own transactions, retrying with smaller
    /// chunks when the page's text alone still overflows the on-device
    /// model's context window. See the long comment above this
    /// function's call site (`extractStatement`'s per-page loop) for the
    /// real regression this fixes.
    private func extractPageOutcome(
        _ pageText: String, pageNumber: Int, totalPages: Int, metadataOnly: Bool
    ) async -> ExtractedStatementPageOutcome {
        await extractChunk(pageText, pageNumber: pageNumber, totalPages: totalPages, depth: 0, metadataOnly: metadataOnly)
    }

    /// Extracts one chunk of a page's text -- the whole page at
    /// `depth == 0`, or one half of a smaller chunk on a retry. Recurses
    /// by splitting the chunk in half (`splitPageTextInHalf`) and
    /// extracting each half separately, but *only* when this chunk's own
    /// failure classifies as `.statementTooLong` -- a smaller chunk
    /// can't fix a different kind of failure (a guardrail violation, a
    /// decoding mismatch), so those are never retried this way. Bottoms
    /// out either at `maxPageSplitDepth` or when `splitPageTextInHalf`
    /// says the chunk can't be split any smaller (down to one line),
    /// whichever comes first -- at that point the chunk's own failure is
    /// the result. Each recursive call still gets its own fresh
    /// `LanguageModelSession`, for the same reason the outer per-page
    /// loop does: no accumulated transcript from a sibling chunk should
    /// ever count against this chunk's own context budget.
    private func extractChunk(
        _ text: String, pageNumber: Int, totalPages: Int, depth: Int, metadataOnly: Bool
    ) async -> ExtractedStatementPageOutcome {
        let session = LanguageModelSession(instructions: metadataOnly ? Self.metadataOnlyInstructions : Self.instructions)
        do {
            let response = try await session.respond(generating: LocalExtractionResult.self) {
                "Here is a page of the statement's extracted text:\n\n\(text)"
            }
            let transactions = response.content.transactions.map {
                ExtractedStatementTransaction(date: $0.date, description: $0.description, amount: $0.amount, notes: $0.notes)
            }
            let outcome = ExtractedStatementPageOutcome.success(
                statementDate: response.content.statementDate.isEmpty ? nil : response.content.statementDate,
                beginningBalance: response.content.beginningBalance.isEmpty ? nil : response.content.beginningBalance,
                endingBalance: response.content.endingBalance.isEmpty ? nil : response.content.endingBalance,
                transactions: transactions
            )
            // Defense-in-depth, not the model's own good behaviour: see
            // `stripTransactionsIfMetadataOnly`'s own doc comment
            // (`SaldimaCore/ImportLocalAI.swift`) for why this call --
            // not `metadataOnlyInstructions` above -- is what actually
            // guarantees a metadata-only page never contributes a
            // transaction row.
            return stripTransactionsIfMetadataOnly(outcome, metadataOnly: metadataOnly)
        } catch {
            let classified = Self.classify(error)
            if case .statementTooLong = classified,
               depth < Self.maxPageSplitDepth,
               let (first, second) = splitPageTextInHalf(text) {
                let firstOutcome = await extractChunk(
                    first, pageNumber: pageNumber, totalPages: totalPages, depth: depth + 1, metadataOnly: metadataOnly
                )
                let secondOutcome = await extractChunk(
                    second, pageNumber: pageNumber, totalPages: totalPages, depth: depth + 1, metadataOnly: metadataOnly
                )
                return mergePageChunkOutcomes(firstOutcome, secondOutcome, pageNumber: pageNumber, totalPages: totalPages)
            }
            return .failure(pageNumber: pageNumber, totalPages: totalPages, error: classified)
        }
    }
}

/// The guided-generation schema: a plain Swift struct the model's output
/// is constrained to match, rather than free text this app would then
/// have to parse itself (which was exactly the problem with the removed
/// regex PDF heuristic). Named distinctly from `SaldimaCore`'s public
/// `ExtractedStatementTransaction` -- this is the model-facing shape;
/// `extractStatement` above converts every value to the portable one.
@Generable
private struct LocalExtractedTransaction {
    @Guide(
        description: "The transaction date exactly as it appears in the statement text, e.g. '09/05', 'Sep 15, 2024', or 'Jan 19, 2025'. Do not normalize or reformat it, but if the year is missing from this specific date (e.g. '09/05'), and the statement's own header, footer, or period elsewhere on the page states a year, append that year rather than leaving it off (e.g. '09/05/2024')."
    )
    var date: String

    @Guide(
        description: "The full transaction description or merchant name, joining any wrapped/multi-line text for this one transaction into a single string."
    )
    var description: String

    @Guide(
        description: "The transaction's own amount as a plain decimal string: positive for a deposit or credit (money added to the account, e.g. '44.46'), or with a leading '-' for a withdrawal or debit (money removed from the account, e.g. '-925.00'). Extract deposits/credits just as completely and readily as withdrawals/debits -- never skip or omit a row just because its amount is positive. This must be the transaction's own amount, never a running balance or any other total figure printed on the same line."
    )
    var amount: String

    @Guide(
        description: "A short note if anything about this row was ambiguous or low-confidence (e.g. 'amount vs balance column unclear'), or an empty string if there is nothing to flag."
    )
    var notes: String
}

@Generable
private struct LocalExtractionResult {
    @Guide(
        description: "This page's statement date -- the statement's own closing/ending date, exactly as printed (e.g. '09/05', '09/05/2024', or 'Sep 15, 2024'), resolving the full year from anywhere else on this page or the statement's own header/footer whenever possible. An empty string if this page doesn't show it."
    )
    var statementDate: String

    @Guide(
        description: "This page's statement beginning/previous balance -- labeled \"Previous Balance\" or \"Beginning Balance\" on most statements -- as a plain decimal string in the same format as a transaction amount (e.g. '1234.56', or '-250.00' if negative). An empty string if this page doesn't show it."
    )
    var beginningBalance: String

    @Guide(
        description: "This page's statement ending/closing balance, as a plain decimal string in the same format as a transaction amount (e.g. '1234.56', or '-250.00' if negative). An empty string if this page doesn't show it."
    )
    var endingBalance: String

    @Guide(
        description: "Every distinct transaction line item found in the statement text provided, in the order they appear. Do not invent rows, and do not merge two different transactions into one."
    )
    var transactions: [LocalExtractedTransaction]
}
