// SPDX-License-Identifier: AGPL-3.0-only
import Synchronization

import SaldimaCore

/// Scriptable `StatementExtractor`. Never use outside tests -- no test
/// anywhere makes a real on-device model call, and this app's real
/// `OnDeviceStatementExtractor` (app target only) can't run in a test
/// environment at all (it needs a physical Apple Silicon device with
/// Apple Intelligence enabled; see `StatementExtractor`'s own doc
/// comment).
public final class FakeStatementExtractor: StatementExtractor, Sendable {
    private struct State: Sendable {
        var availability: StatementExtractorAvailability = .available
        var transactions: [ExtractedStatementTransaction] = []
        var extractionError: Error?
        var receivedPageTexts: [[String]] = []
    }

    private let state = Mutex(State())

    public init() {}

    public func setAvailability(_ availability: StatementExtractorAvailability) {
        state.withLock { $0.availability = availability }
    }

    public func setTransactions(_ transactions: [ExtractedStatementTransaction]) {
        state.withLock {
            $0.transactions = transactions
            $0.extractionError = nil
        }
    }

    public func setExtractionError(_ error: Error) {
        state.withLock { $0.extractionError = error }
    }

    public var receivedPageTexts: [[String]] {
        state.withLock { $0.receivedPageTexts }
    }

    public func availability() -> StatementExtractorAvailability {
        state.withLock { $0.availability }
    }

    public func extractTransactions(fromPageTexts pageTexts: [String]) async throws -> [ExtractedStatementTransaction] {
        let (transactions, error): ([ExtractedStatementTransaction], Error?) = state.withLock {
            $0.receivedPageTexts.append(pageTexts)
            return ($0.transactions, $0.extractionError)
        }
        if let error { throw error }
        return transactions
    }
}
