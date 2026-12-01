// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaCore

private func cents(_ rows: [ImportRow]) throws -> [String] {
    try rows.map { try $0.amount.formatted(fraction: 100) }
}

@Suite("On-device-AI-extracted statement mapping")
struct ImportLocalAITests {
    @Test("maps a clean extracted transaction, reusing the normal date/amount parsers")
    func mapsCleanTransaction() throws {
        let transaction = ExtractedStatementTransaction(date: "01/15/2024", description: "Grocery Store", amount: "-45.67")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.source == .localAI)
        #expect(result.rows.count == 1)
        let row = result.rows[0]
        #expect(row.date == "2024-01-15")
        #expect(try cents(result.rows) == ["-45.67"])
        #expect(row.payee == "Grocery Store")
        #expect(row.memo == "")
        #expect(row.category == "")
        #expect(row.splits.isEmpty)
    }

    @Test("always carries a leading experimental-review disclaimer warning")
    func alwaysWarnsExperimental() {
        let result = mapExtractedStatementTransactions([])
        #expect(result.source == .localAI)
        #expect(result.rows.isEmpty)
        #expect(result.warnings.count == 1)
        #expect(result.warnings[0].localizedCaseInsensitiveContains("experimental"))
    }

    @Test("skips a transaction with an unparseable date, with a warning, never fabricating a row")
    func skipsInvalidDate() {
        let transaction = ExtractedStatementTransaction(date: "not a date", description: "Mystery", amount: "10.00")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.isEmpty)
        #expect(result.warnings.contains { $0.contains("date") })
    }

    @Test("skips a transaction with an unparseable amount, with a warning, never fabricating a row")
    func skipsInvalidAmount() {
        let transaction = ExtractedStatementTransaction(date: "01/15/2024", description: "Mystery", amount: "not-a-number")
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.isEmpty)
        #expect(result.warnings.contains { $0.contains("amount") })
    }

    @Test("surfaces the model's own notes field as a warning, without skipping the row")
    func surfacesNotes() throws {
        let transaction = ExtractedStatementTransaction(
            date: "01/15/2024", description: "Ambiguous Row", amount: "10.00", notes: "amount vs balance column unclear"
        )
        let result = mapExtractedStatementTransactions([transaction])
        #expect(result.rows.count == 1)
        #expect(result.warnings.contains { $0.contains("amount vs balance column unclear") })
    }

    @Test("maps a mixed batch, skipping only the bad rows and preserving order")
    func mapsMixedBatch() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Good One", amount: "-20.00"),
            ExtractedStatementTransaction(date: "bad date", description: "Bad Date", amount: "5.00"),
            ExtractedStatementTransaction(date: "01/16/2024", description: "Good Two", amount: "15.00"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.map(\.payee) == ["Good One", "Good Two"])
    }

    @Test("maps both a deposit (positive) and a withdrawal (negative) from the same batch, neither direction dropped")
    func mapsBothDepositAndWithdrawal() throws {
        let transactions = [
            ExtractedStatementTransaction(date: "01/15/2024", description: "Paycheck Deposit", amount: "1500.00"),
            ExtractedStatementTransaction(date: "01/16/2024", description: "Grocery Withdrawal", amount: "-45.67"),
        ]
        let result = mapExtractedStatementTransactions(transactions)
        #expect(result.rows.map(\.payee) == ["Paycheck Deposit", "Grocery Withdrawal"])
        #expect(try cents(result.rows) == ["1500.00", "-45.67"])
    }

    @Test("resolves a yearless date (e.g. '09/05') using the full statement text passed alongside the batch")
    func resolvesYearlessDateWithStatementContext() throws {
        let transaction = ExtractedStatementTransaction(date: "09/05", description: "No Year On This Row", amount: "10.00")
        let result = mapExtractedStatementTransactions(
            [transaction],
            statementText: "Account Statement -- Period Ending 09/30/2024",
            fallbackYear: 1999
        )
        #expect(result.rows.count == 1)
        #expect(result.rows[0].date == "2024-09-05")
    }

    @Test("falls back to the given fallback year for a yearless date when the statement text has none")
    func resolvesYearlessDateWithFallbackYear() throws {
        let transaction = ExtractedStatementTransaction(date: "09/05", description: "No Year Anywhere", amount: "10.00")
        let result = mapExtractedStatementTransactions([transaction], statementText: "", fallbackYear: 2031)
        #expect(result.rows.count == 1)
        #expect(result.rows[0].date == "2031-09-05")
    }
}
