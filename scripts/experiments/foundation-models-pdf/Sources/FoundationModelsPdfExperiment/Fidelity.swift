// SPDX-License-Identifier: AGPL-3.0-only
// THROWAWAY EXPERIMENT -- see ../README.md.
import Foundation

/// Fidelity scoring: matches the model's extracted transactions back to
/// the statement's known ground truth (which we control, since we
/// generated the PDF) and reports real counts -- correct / wrong amount /
/// missed / hallucinated-extra -- rather than a vibe.
struct FidelityReport {
    let documentKind: String
    let totalGroundTruth: Int
    var correct: [String] = []
    var wrongAmount: [(groundTruth: String, expected: String, got: String)] = []
    var missed: [String] = []
    var extraHallucinated: [String] = []

    var summaryLine: String {
        "\(documentKind): \(correct.count)/\(totalGroundTruth) correct, " +
        "\(wrongAmount.count) wrong amount, \(missed.count) missed, " +
        "\(extraHallucinated.count) extra/hallucinated rows"
    }
}

enum Fidelity {
    private static func normalizedWords(_ text: String) -> Set<String> {
        Set(
            text.uppercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 }
        )
    }

    private static func parseAmountCents(_ raw: String) -> Int? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        var negative = false
        if text.hasPrefix("(") && text.hasSuffix(")") {
            negative = true
            text = String(text.dropFirst().dropLast())
        }
        text = text.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        if text.hasPrefix("-") {
            negative = true
            text = String(text.dropFirst())
        }
        guard let value = Double(text) else { return nil }
        let cents = Int((value * 100).rounded())
        return negative ? -cents : cents
    }

    /// Greedy best-match: each ground-truth line claims the best-scoring
    /// unclaimed extracted transaction (by description word overlap +
    /// date match), then we compare amounts for that pair.
    static func score(
        documentKind: String,
        groundTruth: [StatementLine],
        extracted: [ExtractedTransaction]
    ) -> FidelityReport {
        var report = FidelityReport(documentKind: documentKind, totalGroundTruth: groundTruth.count)
        var claimed = Set<Int>()

        for truth in groundTruth {
            let truthWords = normalizedWords(truth.fullDescription)
            var bestIndex: Int?
            var bestScore = 0
            for (index, candidate) in extracted.enumerated() where !claimed.contains(index) {
                let candidateWords = normalizedWords(candidate.description)
                let overlap = truthWords.intersection(candidateWords).count
                let dateBonus = candidate.date.contains(truth.date) || truth.date.contains(candidate.date) ? 1 : 0
                let score = overlap * 2 + dateBonus
                if score > bestScore {
                    bestScore = score
                    bestIndex = index
                }
            }

            let label = "\(truth.date) \(truth.fullDescription) (\(truth.renderedAmountText))"
            guard bestScore > 0, let matchIndex = bestIndex else {
                report.missed.append(label)
                continue
            }
            claimed.insert(matchIndex)
            let candidate = extracted[matchIndex]
            let gotCents = parseAmountCents(candidate.amount)
            if gotCents == truth.amountCents {
                report.correct.append(label)
            } else {
                report.wrongAmount.append((
                    groundTruth: label,
                    expected: truth.renderedAmountText,
                    got: candidate.amount
                ))
            }
        }

        for (index, candidate) in extracted.enumerated() where !claimed.contains(index) {
            report.extraHallucinated.append("\(candidate.date) \(candidate.description) (\(candidate.amount))")
        }
        return report
    }
}
