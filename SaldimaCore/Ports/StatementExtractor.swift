// SPDX-License-Identifier: AGPL-3.0-only

/// "Process Statement with Local AI": on-device extraction of transaction
/// line items from a PDF statement's already-extracted page text, via
/// Apple's Foundation Models framework (`SystemLanguageModel`,
/// `LanguageModelSession`, `@Generable`/`@Guide` guided generation).
///
/// `FoundationModels` is Apple-only and would stop `SaldimaCore` building
/// on Linux (this module's own hard rule -- see `CLAUDE.md`), so this
/// protocol is the seam: nothing in `SaldimaCore` ever imports
/// `FoundationModels`. Tests inject `SaldimaTestKit`'s
/// `FakeStatementExtractor`; the real `LanguageModelSession`-backed
/// implementation (`OnDeviceStatementExtractor`) lives only in the
/// `Saldima` app target, which is Apple-only already.
///
/// Feasibility was explored first on branch
/// `experiment/foundation-models-pdf-extraction` -- its `@Generable`
/// schema and `LanguageModelSession` call shape are what
/// `OnDeviceStatementExtractor` ports for real. That experiment also
/// found this can never be verified in CI: GitHub's hosted macOS runners
/// are virtualized and `SystemLanguageModel.default.availability` always
/// reports `.unavailable(.deviceNotEligible)` there, regardless of what a
/// real physical device would report. Extraction accuracy on a real
/// statement is unproven until tried on the owner's own physical device.
public protocol StatementExtractor: Sendable {
    /// Checked fresh before every attempt, never cached: Apple
    /// Intelligence's own availability can change between launches (the
    /// user enables/disables it in Settings, or the model finishes
    /// downloading) without this app restarting.
    func availability() -> StatementExtractorAvailability

    /// Extracts transaction line items -- plus, best-effort, the
    /// statement's own closing date and ending balance -- from
    /// already-extracted page text (one string per PDF page, in page
    /// order -- PDF text extraction itself is `PDFKit`, done by the
    /// Apple-only caller before this is reached, the same division
    /// `ImportPdf.swift` used to draw against `PDFStatementReader.swift`
    /// before the old heuristic was removed). Only ever called once
    /// `availability()` has just reported `.available`; never automatic
    /// or backgrounded -- only from a user-tapped "Process Statement
    /// with Local AI".
    func extractStatement(fromPageTexts pageTexts: [String]) async throws -> ExtractedStatement
}

/// One statement's worth of on-device extraction: every transaction line
/// item found, plus the statement-level fields `ImportStatementView` uses
/// to pre-fill `ReconcileView`'s own "Statement date"/"Statement ending
/// balance" fields on a successful extraction. Either header field is
/// `nil` when no page reported it -- callers never fabricate a value.
public struct ExtractedStatement: Sendable, Hashable, Codable {
    public let statementDate: String?
    public let endingBalance: String?
    public let transactions: [ExtractedStatementTransaction]

    public init(
        statementDate: String? = nil,
        endingBalance: String? = nil,
        transactions: [ExtractedStatementTransaction] = []
    ) {
        self.statementDate = statementDate
        self.endingBalance = endingBalance
        self.transactions = transactions
    }
}

public enum StatementExtractorAvailability: Sendable, Equatable {
    case available
    case unavailable(StatementExtractorUnavailableReason)
}

/// Mirrors Apple's own `SystemLanguageModel.Availability.UnavailableReason`
/// one-for-one (`.deviceNotEligible`, `.appleIntelligenceNotEnabled`,
/// `.modelNotReady`), translated by the app-target implementation so this
/// portable module never needs to import `FoundationModels` to know the
/// shape. `.other` covers any reason Apple's SDK reports that this app
/// doesn't recognize yet (a newer SDK adding a case, say), carrying a
/// human-readable description rather than silently discarding it.
public enum StatementExtractorUnavailableReason: Sendable, Equatable {
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case other(String)
}

/// One transaction line item as the model reported it, before this app's
/// own `mapExtractedStatementTransactions` validates/parses `date` and
/// `amount` the normal way (never trusting the model's own formatting).
public struct ExtractedStatementTransaction: Sendable, Hashable, Codable {
    public let date: String
    public let description: String
    public let amount: String
    public let notes: String

    public init(date: String, description: String, amount: String, notes: String = "") {
        self.date = date
        self.description = description
        self.amount = amount
        self.notes = notes
    }
}

public enum StatementExtractorError: Error, Equatable, Sendable {
    case notAvailable(StatementExtractorUnavailableReason)
    case extractionFailed(String)
}
