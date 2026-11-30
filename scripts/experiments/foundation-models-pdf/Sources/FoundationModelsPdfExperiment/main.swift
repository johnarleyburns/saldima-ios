// SPDX-License-Identifier: AGPL-3.0-only
// THROWAWAY EXPERIMENT -- see ../README.md.
//
// Entry point. Prints a clearly-delimited log so the GitHub Actions job
// log is a readable, honest record of what actually happened:
//   1. Whether SystemLanguageModel is even available in this environment.
//   2. If so, per-document (checking vs. credit-card) real fidelity
//      counts against the known ground truth.
// If the model isn't available, this prints the exact reason and exits
// 0 (a non-eligible environment is an expected, informative outcome for
// this experiment, not a script bug) rather than exiting non-zero and
// failing the workflow.
import FoundationModels
import Foundation

print("=== FoundationModels PDF-statement extraction experiment ===")
print("This is throwaway experimental code -- see scripts/experiments/foundation-models-pdf/README.md")
print("")

let model = SystemLanguageModel.default
print("SystemLanguageModel.default.availability = \(String(describing: model.availability))")

guard case .available = model.availability else {
    print("")
    print("RESULT: FoundationModels is NOT available in this environment.")
    print("The on-device model could not be used, so no extraction was attempted.")
    print("This is itself the headline finding if running in CI -- see README.md.")
    exit(0)
}

print("Model is available. Proceeding with the real extraction test.")
print("")

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fm-pdf-experiment-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

let statements = [SampleStatements.checking(), SampleStatements.creditCard()]

for statement in statements {
    print("--------------------------------------------------------------")
    print("DOCUMENT: \(statement.kind) -- \(statement.title)")
    print("Provenance: \(statement.provenanceSummary)")

    let pdfURL = tempDir.appendingPathComponent("\(statement.kind).pdf")
    PDFRenderer.render(statement, to: pdfURL)
    print("Generated PDF: \(pdfURL.path)")

    let pageTexts = extractPageTexts(from: pdfURL)
    print("PDFKit extracted \(pageTexts.count) page(s) of text.")
    for (i, text) in pageTexts.enumerated() {
        print("  page \(i + 1): \(text.count) characters extracted")
    }

    var allExtracted: [ExtractedTransaction] = []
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

    for (index, pageText) in pageTexts.enumerated() {
        guard !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
        do {
            let response = try await session.respond(
                generating: ExtractionResult.self
            ) {
                "Here is page \(index + 1) of the statement's extracted text:\n\n\(pageText)"
            }
            allExtracted.append(contentsOf: response.content.transactions)
            print("  page \(index + 1): model returned \(response.content.transactions.count) transaction(s)")
        } catch {
            print("  page \(index + 1): generation FAILED -- \(error)")
        }
    }

    let report = Fidelity.score(documentKind: statement.kind, groundTruth: statement.allLines, extracted: allExtracted)
    print("")
    print("FIDELITY -- \(report.summaryLine)")
    if !report.wrongAmount.isEmpty {
        print("  Wrong amounts:")
        for item in report.wrongAmount {
            print("    expected \(item.expected), got \(item.got) -- \(item.groundTruth)")
        }
    }
    if !report.missed.isEmpty {
        print("  Missed:")
        for item in report.missed {
            print("    \(item)")
        }
    }
    if !report.extraHallucinated.isEmpty {
        print("  Extra/hallucinated rows the model invented:")
        for item in report.extraHallucinated {
            print("    \(item)")
        }
    }
    print("")
}

print("=== Experiment complete ===")
