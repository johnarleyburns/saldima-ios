// SPDX-License-Identifier: AGPL-3.0-only

import Testing

@testable import SaldimaBook
import SaldimaCore

private func cents(_ money: Money) throws -> String {
    try money.formatted(fraction: 100)
}

@Suite("SimpleFIN transaction mapping")
struct ImportSimplefinTests {
    @Test("maps a posted withdrawal with no sign flip")
    func mapsPostedWithdrawal() throws {
        let transaction = SimplefinTransaction(
            id: "TXN-1", description: "Coffee Shop", amount: "-4.50", posted: 1_700_000_000
        )
        let result = mapSimplefinTransactions([transaction])
        #expect(result.source == .liveSync)
        #expect(result.warnings.isEmpty)
        #expect(result.rows.count == 1)
        let row = result.rows[0]
        #expect(row.date == "2023-11-14")
        #expect(try cents(row.amount) == "-4.50")
        #expect(row.payee == "Coffee Shop")
        #expect(row.memo == "")
        #expect(row.reference == "TXN-1")
        #expect(row.category == "")
        #expect(row.splits.isEmpty)
    }

    @Test("maps a posted deposit as positive with no sign flip")
    func mapsPostedDeposit() throws {
        let transaction = SimplefinTransaction(
            id: "TXN-2", description: "Employer", amount: "1500.00", posted: 1_577_836_800
        )
        let result = mapSimplefinTransactions([transaction])
        let row = try #require(result.rows.first)
        #expect(row.date == "2020-01-01")
        #expect(try cents(row.amount) == "1500.00")
        #expect(row.reference == "TXN-2")
    }

    @Test("skips a pending transaction (posted == 0) silently, without a warning")
    func skipsPending() {
        let pending = SimplefinTransaction(id: "TXN-3", description: "Pending charge", amount: "-10.00", posted: 0)
        let result = mapSimplefinTransactions([pending])
        #expect(result.rows.isEmpty)
        #expect(result.warnings.isEmpty)
    }

    @Test("skips a transaction with an unparseable amount, with a warning")
    func skipsInvalidAmount() {
        let bad = SimplefinTransaction(id: "TXN-4", description: "Garbled", amount: "not-a-number", posted: 1_700_000_000)
        let result = mapSimplefinTransactions([bad])
        #expect(result.rows.isEmpty)
        #expect(result.warnings.count == 1)
        #expect(result.warnings[0].contains("TXN-4"))
    }

    @Test("maps only the posted rows among a mix, preserving order")
    func mapsMixedBatch() throws {
        let transactions = [
            SimplefinTransaction(id: "TXN-5", description: "Groceries", amount: "-20.00", posted: 1_700_000_000),
            SimplefinTransaction(id: "TXN-6", description: "Still pending", amount: "-5.00", posted: 0),
            SimplefinTransaction(id: "TXN-7", description: "Refund", amount: "20.00", posted: 1_700_086_400),
        ]
        let result = mapSimplefinTransactions(transactions)
        #expect(result.rows.map(\.reference) == ["TXN-5", "TXN-7"])
        #expect(result.rows[0].date == "2023-11-14")
        #expect(result.rows[1].date == "2023-11-15")
    }

    @Test("returns an empty, warning-free result for no transactions")
    func mapsEmpty() {
        let result = mapSimplefinTransactions([])
        #expect(result.source == .liveSync)
        #expect(result.rows.isEmpty)
        #expect(result.warnings.isEmpty)
    }
}
