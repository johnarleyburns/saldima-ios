// SPDX-License-Identifier: AGPL-3.0-only
import Testing

import SaldimaTestKit
@testable import SaldimaBook
import SaldimaCore

/// Locks in the stream contract `StatementExtractor.extractStatement` now
/// returns (added so "Process Statement with Local AI" can show real,
/// per-page progress on a call that can otherwise run for several
/// minutes with nothing to show): zero or more `.progress` updates
/// followed by exactly one `.finished` carrying the real result, or the
/// stream throwing instead of ever producing a `.finished`. Exercised
/// here through `FakeStatementExtractor` -- the real
/// `OnDeviceStatementExtractor` is Apple-only (`FoundationModels`) and
/// can't run outside a physical device, so its own per-page
/// `.pageCompleted` progress emission is unverified until the owner
/// re-tries a real statement (consistent with this repo's own
/// documented limit for that file).
@Suite("StatementExtractor's extraction-update stream contract")
struct StatementExtractorStreamTests {
    @Test("a successful extraction yields exactly one .finished carrying the scripted result, nothing after")
    func successYieldsExactlyOneFinished() async throws {
        let fake = FakeStatementExtractor()
        let transaction = ExtractedStatementTransaction(date: "01/15/2024", description: "Row", amount: "10.00")
        fake.setTransactions([transaction])
        fake.setStatementInfo(statementDate: "01/31/2024", beginningBalance: "450.00", endingBalance: "500.00")

        var updates: [StatementExtractionUpdate] = []
        for try await update in fake.extractStatement(fromPageTexts: ["page one"], metadataOnlyPages: []) {
            updates.append(update)
        }

        #expect(updates.count == 1)
        guard case .finished(let result) = updates[0] else {
            Issue.record("expected a single .finished update, got \(updates)")
            return
        }
        #expect(result.transactions == [transaction])
        #expect(result.statementDate == "01/31/2024")
        #expect(result.beginningBalance == "450.00")
        #expect(result.endingBalance == "500.00")
    }

    @Test("a scripted failure throws from the stream itself, never producing a .finished")
    func failureThrowsFromTheStream() async {
        let fake = FakeStatementExtractor()
        fake.setExtractionError(StatementExtractorError.statementTooLong)

        await #expect(throws: StatementExtractorError.statementTooLong) {
            for try await _ in fake.extractStatement(fromPageTexts: ["page one"], metadataOnlyPages: []) {}
        }
    }

    @Test("records which page indices were flagged metadata-only, for a caller-side test to assert on")
    func recordsMetadataOnlyPages() async throws {
        let fake = FakeStatementExtractor()
        for try await _ in fake.extractStatement(fromPageTexts: ["cover", "row", "summary"], metadataOnlyPages: [0, 2]) {}
        #expect(fake.receivedMetadataOnlyPages == [[0, 2]])
    }
}
