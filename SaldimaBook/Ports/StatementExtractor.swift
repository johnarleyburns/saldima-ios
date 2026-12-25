// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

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
    ///
    /// A real multi-page statement can take several minutes end to end
    /// with nothing else to show for it in the meantime, so this
    /// returns a stream rather than a single opaque `async throws`
    /// value: zero or more `.progress` updates for real, already-
    /// existing steps (`OnDeviceStatementExtractor`'s per-page loop), in
    /// order, followed by exactly one `.finished` carrying the real
    /// result -- the same `ExtractedStatement` the old
    /// `async throws -> ExtractedStatement` signature used to return
    /// directly. A failure ends the stream by throwing (the same way
    /// `aggregateExtractedStatementPages` always has), never by
    /// returning a `.finished` on an error path. A stream -- rather than
    /// a separate `@Sendable` progress-callback parameter -- lets a
    /// caller drive its own UI updates with a plain `for try await` loop
    /// on whichever actor it's already isolated to (typically
    /// `@MainActor` for a SwiftUI view), with no closure crossing an
    /// actor boundary to get there.
    ///
    /// `metadataOnlyPages` names every index into `pageTexts` (0-based,
    /// matching that array -- not the post-blank-filtering page number
    /// used in `StatementExtractionProgress`) that the owner's own "No
    /// transactions on first/last page" review checkboxes have flagged:
    /// a cover/summary page that should only ever be asked for this
    /// page's own statement date/beginning balance/ending balance, never
    /// transaction line items -- the real reported bug being that a
    /// balance-summary line on such a page gets misparsed as one. Empty
    /// by default for a caller with no such page to flag (every existing
    /// test/fake call site before this parameter existed).
    func extractStatement(
        fromPageTexts pageTexts: [String], metadataOnlyPages: Set<Int>
    ) -> AsyncThrowingStream<StatementExtractionUpdate, Error>
}

/// Real progress during a `StatementExtractor.extractStatement` call --
/// each case corresponds to a step that actually happens in the real
/// per-page extraction loop (`OnDeviceStatementExtractor`), never a fake
/// evenly-spaced progress bar. The PDF text extraction PDFKit does
/// *before* this protocol is ever called has no case here -- that step
/// happens in the app-target caller (`ImportStatementView`), which
/// reports its own status for it directly, before this stream starts.
public enum StatementExtractionProgress: Sendable, Equatable {
    /// One page's own on-device model call just finished -- successfully
    /// or not; `aggregateExtractedStatementPages`'s merge policy (keep
    /// every page that succeeded, warn about the rest) still applies at
    /// the very end either way. `transactionsSoFar` is the running total
    /// across every page that *has* succeeded so far, in page order, so
    /// a caller can show real, concrete progress (e.g. "page 2 of 5 --
    /// 14 transactions found so far") instead of a static spinner.
    case pageCompleted(pageNumber: Int, totalPages: Int, transactionsSoFar: Int)
}

/// One element of the stream `extractStatement` returns. See that
/// method's own doc comment for the stream's overall contract.
public enum StatementExtractionUpdate: Sendable {
    case progress(StatementExtractionProgress)
    case finished(ExtractedStatement)
}

/// One statement's worth of on-device extraction: every transaction line
/// item found, plus the statement-level fields `ImportStatementView` uses
/// to pre-fill `ReconcileView`'s own "Statement date"/"Statement ending
/// balance" fields on a successful extraction. Either header field is
/// `nil` when no page reported it -- callers never fabricate a value.
public struct ExtractedStatement: Sendable, Hashable, Codable {
    public let statementDate: String?
    /// The statement's opening/previous balance (printed as "Previous
    /// Balance" or "Beginning Balance" on most real statements) --
    /// `nil` when no page reported it, the same discipline
    /// `statementDate`/`endingBalance` already follow. Added alongside
    /// those two existing fields so `ImportStatementView`'s review
    /// screen can show and let the owner correct all three statement-
    /// level figures before a `Statement` record is created on commit.
    public let beginningBalance: String?
    public let endingBalance: String?
    public let transactions: [ExtractedStatementTransaction]
    /// One entry per page that failed to extract but didn't take down
    /// the whole statement -- every page that *did* succeed is still
    /// returned above. Empty when every attempted page succeeded.
    /// `aggregateExtractedStatementPages` (`ImportLocalAI.swift`) is
    /// what actually produces these; this field only exists so that
    /// partial-failure information can travel from
    /// `OnDeviceStatementExtractor` through to `ImportStatementView`'s
    /// preview screen instead of being silently dropped.
    public let warnings: [String]

    public init(
        statementDate: String? = nil,
        beginningBalance: String? = nil,
        endingBalance: String? = nil,
        transactions: [ExtractedStatementTransaction] = [],
        warnings: [String] = []
    ) {
        self.statementDate = statementDate
        self.beginningBalance = beginningBalance
        self.endingBalance = endingBalance
        self.transactions = transactions
        self.warnings = warnings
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

    /// The one canonical human-readable explanation for each reason --
    /// shared by `StatementExtractorError.errorDescription` below and by
    /// `ImportStatementView`'s "Local AI processing isn't available"
    /// alert, so the wording can never drift between the two surfaces
    /// that show it.
    public var userMessage: String {
        switch self {
        case .deviceNotEligible:
            return "This device doesn't support Apple Intelligence."
        case .appleIntelligenceNotEnabled:
            return "Apple Intelligence isn't enabled on this device. Turn it on in Settings \u{2192} Apple Intelligence & Siri, then try again."
        case .modelNotReady:
            return "Apple Intelligence's on-device model isn't ready yet \u{2014} it may still be downloading. Try again in a bit."
        case .other(let description):
            return "Local AI processing isn't available right now (\(description))."
        }
    }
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

/// Every failure `StatementExtractor.extractStatement` can throw.
/// Conforms to `LocalizedError` with a real, specific `errorDescription`
/// for every case -- Swift's default `Error` → `NSError` bridging (used
/// whenever a thrown error's own type has no `LocalizedError`
/// conformance) has no idea what any of these cases mean, and surfaces
/// only the deeply unhelpful "The operation couldn't be completed.
/// (SaldimaCore.StatementExtractorError error N.)", where `N` is just
/// the case's zero-based declaration order -- confirmed empirically
/// (`notAvailable` bridges to code 0, `extractionFailed` to code 1).
/// That default is exactly what the owner saw on a real device before
/// this type gained the conformance below: `ImportStatementView` reads
/// `error.localizedDescription`, which only consults `errorDescription`
/// when the concrete error type provides one.
public enum StatementExtractorError: Error, Equatable, Sendable {
    case notAvailable(StatementExtractorUnavailableReason)
    /// A page's text pushed the on-device model's session past its own
    /// limited context window -- Apple's own
    /// `LanguageModelSession.GenerationError.exceededContextWindowSize`,
    /// detected by `OnDeviceStatementExtractor` and translated to this
    /// portable case so `SaldimaCore` never needs to import
    /// `FoundationModels` to describe it. Each page already gets its
    /// own fresh session (see `OnDeviceStatementExtractor`'s doc
    /// comment), so this means one single page's own text -- not the
    /// whole statement -- was too long/dense on its own. By the time a
    /// caller ever sees this case, `OnDeviceStatementExtractor` has
    /// already retried that one page by splitting its text into smaller
    /// and smaller chunks (`splitPageTextInHalf`/`mergePageChunkOutcomes`
    /// in `ImportLocalAI.swift`) and every one of them still failed the
    /// same way -- this is the genuinely irreducible case, not the first
    /// attempt.
    case statementTooLong
    /// Any other extraction failure the on-device model/SDK reported --
    /// a guardrail violation, a decoding mismatch, an unsupported
    /// locale, or anything else this app doesn't have a more specific
    /// case for yet. Carries the underlying error's own
    /// `localizedDescription` for diagnosis; never shown to the owner
    /// as the *whole* message (see `errorDescription` below), only
    /// folded into an already-actionable sentence.
    case extractionFailed(String)
}

extension StatementExtractorError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notAvailable(let reason):
            return reason.userMessage
        case .statementTooLong:
            return "This statement has a page with too much text for on-device processing. Try \u{201c}View statement (PDF)\u{2026}\u{201d} on the Reconcile screen to enter those transactions manually instead."
        case .extractionFailed(let message):
            return "The on-device model couldn't read part of this statement (\(message)). Try again, or use \u{201c}View statement (PDF)\u{2026}\u{201d} on the Reconcile screen to enter the remaining transactions manually."
        }
    }
}
