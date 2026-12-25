// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Reproduces the real-device bug: "couldn't process that statement: the
/// operation couldn't be completed. (SaldimaCore.StatementExtractorError
/// error 1.)" -- Swift's default `Error` -> `NSError` bridging for a type
/// with no `LocalizedError` conformance, which names the thrown case only
/// by its zero-based declaration order ("error 1" = `extractionFailed`,
/// the *second* declared case; confirmed by bridging both cases to
/// `NSError` and reading `.code` -- `notAvailable` is 0, `extractionFailed`
/// is 1). Locks in that every case now has a real, specific
/// `errorDescription` instead, and that `Error.localizedDescription`
/// (what `ImportStatementView` actually reads) uses it rather than ever
/// falling back to that generic bridged text again.
@Suite("StatementExtractorError messaging")
struct StatementExtractorErrorTests {
    /// Every case this type can hold, each with representative associated
    /// values -- enum cases with payloads can't be `CaseIterable`, so this
    /// list is this test's own exhaustiveness check. Add a new case here
    /// whenever one is added to the real type, or this suite stops
    /// actually covering "every case".
    static let allCases: [StatementExtractorError] = [
        .notAvailable(.deviceNotEligible),
        .notAvailable(.appleIntelligenceNotEnabled),
        .notAvailable(.modelNotReady),
        .notAvailable(.other("a future SDK reason")),
        .statementTooLong,
        .extractionFailed("decoding failure: mismatched schema"),
    ]

    @Test("every case has a real, non-empty errorDescription")
    func everyCaseHasADescription() {
        for error in Self.allCases {
            let description = error.errorDescription
            #expect(description != nil, "\(error) has no errorDescription")
            #expect(!(description ?? "").isEmpty, "\(error) has an empty errorDescription")
        }
    }

    @Test("localizedDescription never falls back to the generic NSError-bridged text")
    func neverFallsBackToGenericBridgedText() {
        for error in Self.allCases {
            let message = (error as Error).localizedDescription
            #expect(!message.contains("couldn't be completed"), "\(error) fell back to the default bridged message: \(message)")
            #expect(!message.contains("StatementExtractorError error"), "\(error) fell back to the default bridged message: \(message)")
        }
    }

    @Test("localizedDescription matches errorDescription exactly (LocalizedError is actually wired up)")
    func localizedDescriptionUsesErrorDescription() {
        for error in Self.allCases {
            #expect((error as Error).localizedDescription == error.errorDescription)
        }
    }

    @Test(".statementTooLong tells the owner what to do, not a raw SDK name")
    func statementTooLongIsActionable() {
        let message = StatementExtractorError.statementTooLong.errorDescription ?? ""
        #expect(message.localizedCaseInsensitiveContains("too much text") || message.localizedCaseInsensitiveContains("too long"))
        #expect(message.contains("View statement (PDF)"))
    }

    @Test(".extractionFailed folds the underlying detail into an actionable sentence, never showing it bare")
    func extractionFailedIsActionable() {
        let message = StatementExtractorError.extractionFailed("some underlying SDK detail").errorDescription ?? ""
        #expect(message.contains("some underlying SDK detail"))
        #expect(message != "some underlying SDK detail")
        #expect(message.contains("View statement (PDF)"))
    }

    @Test("every unavailability reason has its own real userMessage, reused by both the alert and the thrown error")
    func everyUnavailableReasonHasAMessage() {
        let reasons: [StatementExtractorUnavailableReason] = [
            .deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady, .other("some reason"),
        ]
        for reason in reasons {
            #expect(!reason.userMessage.isEmpty)
            #expect(StatementExtractorError.notAvailable(reason).errorDescription == reason.userMessage)
        }
    }
}
