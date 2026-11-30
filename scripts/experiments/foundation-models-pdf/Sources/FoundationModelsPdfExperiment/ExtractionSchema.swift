// SPDX-License-Identifier: AGPL-3.0-only
// THROWAWAY EXPERIMENT -- see ../README.md.
//
// The guided-generation schema: a plain Swift struct the model's output
// is constrained to match. This is the part of the task we most wanted to
// confirm for real -- that @Generable/@Guide really does let you hand the
// model a Swift type and get that type back, rather than free text you
// then have to parse yourself (which is exactly the problem with the old
// regex heuristic this experiment is standing in for).
import FoundationModels

@Generable
struct ExtractedTransaction {
    @Guide(description: "The transaction date exactly as it appears in the statement text, e.g. '09/05', 'Sep 15, 2024', or 'Jan 19, 2025'. Do not normalize or reformat it.")
    var date: String

    @Guide(description: "The full transaction description or merchant name, joining any wrapped/multi-line text for this one transaction into a single string.")
    var description: String

    @Guide(description: "The transaction's own amount as a plain decimal string with a leading '-' for a negative amount, e.g. '44.46' or '-925.00'. This must be the transaction amount itself, never a running balance or any other total figure printed on the same line.")
    var amount: String

    @Guide(description: "A short note if anything about this row was ambiguous or low-confidence (e.g. 'amount vs balance column unclear'), or an empty string if there is nothing to flag.")
    var notes: String
}

@Generable
struct ExtractionResult {
    @Guide(description: "Every distinct transaction line item found in the statement text provided, in the order they appear. Do not invent rows, and do not merge two different transactions into one.")
    var transactions: [ExtractedTransaction]
}
