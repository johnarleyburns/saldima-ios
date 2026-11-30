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

    public func extractTransactions(fromPageTexts pageTexts: [String]) async throws -> [ExtractedStatementTransaction] {
        guard case .available = availability() else {
            let reason: StatementExtractorUnavailableReason
            if case .unavailable(let unavailableReason) = availability() {
                reason = unavailableReason
            } else {
                reason = .other("unknown")
            }
            throw StatementExtractorError.notAvailable(reason)
        }

        let session = LanguageModelSession(
            instructions: """
            You are extracting transaction line items from a page of a bank or \
            credit-card statement's raw text, as extracted by a PDF text layer. \
            The text may have columns in an unexpected order, wrapped multi-line \
            descriptions, and mixed date formats. Extract every real transaction \
            line item you can find on this page. Do not extract header summary \
            figures (like "Previous Balance" or "New Balance") as if they were \
            transactions, and do not confuse a running-balance column with the \
            transaction's own amount.
            """
        )

        var all: [ExtractedStatementTransaction] = []
        for pageText in pageTexts {
            guard !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            do {
                let response = try await session.respond(generating: LocalExtractionResult.self) {
                    "Here is a page of the statement's extracted text:\n\n\(pageText)"
                }
                all.append(contentsOf: response.content.transactions.map {
                    ExtractedStatementTransaction(date: $0.date, description: $0.description, amount: $0.amount, notes: $0.notes)
                })
            } catch {
                throw StatementExtractorError.extractionFailed(String(describing: error))
            }
        }
        return all
    }
}

/// The guided-generation schema: a plain Swift struct the model's output
/// is constrained to match, rather than free text this app would then
/// have to parse itself (which was exactly the problem with the removed
/// regex PDF heuristic). Named distinctly from `SaldimaCore`'s public
/// `ExtractedStatementTransaction` -- this is the model-facing shape;
/// `extractTransactions` above converts every value to the portable one.
@Generable
private struct LocalExtractedTransaction {
    @Guide(
        description: "The transaction date exactly as it appears in the statement text, e.g. '09/05', 'Sep 15, 2024', or 'Jan 19, 2025'. Do not normalize or reformat it."
    )
    var date: String

    @Guide(
        description: "The full transaction description or merchant name, joining any wrapped/multi-line text for this one transaction into a single string."
    )
    var description: String

    @Guide(
        description: "The transaction's own amount as a plain decimal string with a leading '-' for a negative amount, e.g. '44.46' or '-925.00'. This must be the transaction amount itself, never a running balance or any other total figure printed on the same line."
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
        description: "Every distinct transaction line item found in the statement text provided, in the order they appear. Do not invent rows, and do not merge two different transactions into one."
    )
    var transactions: [LocalExtractedTransaction]
}
