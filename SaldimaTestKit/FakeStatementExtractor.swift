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
        var statementDate: String?
        var endingBalance: String?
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

    /// Scripts the statement-level fields `extractStatement` returns
    /// alongside its transactions (`ExtractedStatement.statementDate`/
    /// `.endingBalance`), either defaulting to `nil` ("this page didn't
    /// show it") when not called.
    public func setStatementInfo(statementDate: String?, endingBalance: String?) {
        state.withLock {
            $0.statementDate = statementDate
            $0.endingBalance = endingBalance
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

    /// Scripted, never the real multi-page/progress loop
    /// `OnDeviceStatementExtractor` runs: yields no `.progress` updates
    /// of its own, just the one scripted `.finished` (or a thrown
    /// error) -- a caller that only cares about the final
    /// `ExtractedStatement` sees identical behaviour either way.
    public func extractStatement(fromPageTexts pageTexts: [String]) -> AsyncThrowingStream<StatementExtractionUpdate, Error> {
        let (transactions, statementDate, endingBalance, error): (
            [ExtractedStatementTransaction], String?, String?, Error?
        ) = state.withLock {
            $0.receivedPageTexts.append(pageTexts)
            return ($0.transactions, $0.statementDate, $0.endingBalance, $0.extractionError)
        }
        return AsyncThrowingStream { continuation in
            if let error {
                continuation.finish(throwing: error)
                return
            }
            continuation.yield(.finished(
                ExtractedStatement(statementDate: statementDate, endingBalance: endingBalance, transactions: transactions)
            ))
            continuation.finish()
        }
    }
}
