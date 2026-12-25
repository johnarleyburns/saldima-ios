// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `RegisterView`'s real GnuCash-faithful rendering rules, verified
/// against GnuCash's own user guide: the Transfer line under Description
/// (GnuCash's Double Line convention) names the other account for a
/// simple two-split transaction, or shows the literal placeholder for a
/// multi-split one; Basic Ledger never expands a transaction's splits,
/// Auto-Split expands only the cursor row, and Transaction Journal always
/// expands every row. All pure and portable, so a desktop- and
/// device-free suite can exercise exactly what each register style shows.
@Suite("Register presentation")
struct RegisterPresentationTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    private let checking = Guid(String(repeating: "1", count: 32))!
    private let groceries = Guid(String(repeating: "2", count: 32))!
    private let dining = Guid(String(repeating: "3", count: 32))!

    private func money(_ text: String) -> Money {
        try! Money.parseHalfUp(text, fraction: 100)
    }

    private func transaction(splitAccounts: [(Guid, String)]) -> StoredTransaction {
        StoredTransaction(
            guid: guid("9"),
            date: "2026-11-18",
            description: "Costco",
            splits: splitAccounts.map { StoredSplit(accountGuid: $0.0, value: money($0.1), guid: guid("8")) }
        )
    }

    // MARK: Transfer line

    @Test("a plain two-split transaction's Transfer line names the other account")
    func transferLineNamesOtherAccount() {
        let names = [groceries: "Expenses:Groceries"]
        let transaction = self.transaction(splitAccounts: [(checking, "-10.00"), (groceries, "10.00")])
        #expect(registerTransferLine(transaction: transaction, accountGuid: checking, accountNames: names) == "Expenses:Groceries")
    }

    @Test("a multi-split (more than two splits) transaction's Transfer line is the literal placeholder")
    func transferLineMultiSplitPlaceholder() {
        let names = [groceries: "Expenses:Groceries", dining: "Expenses:Dining"]
        let transaction = self.transaction(
            splitAccounts: [(checking, "-20.00"), (groceries, "14.00"), (dining, "6.00")]
        )
        #expect(registerTransferLine(transaction: transaction, accountGuid: checking, accountNames: names) == splitTransactionPlaceholder)
    }

    @Test("an unnamed other account still falls back to the placeholder rule's own account-name lookup, not a crash")
    func transferLineUnknownAccountName() {
        let transaction = self.transaction(splitAccounts: [(checking, "-5.00"), (groceries, "5.00")])
        #expect(registerTransferLine(transaction: transaction, accountGuid: checking, accountNames: [:]) == "")
    }

    @Test("a transaction with no identifiable other side (e.g. two splits, both this account) falls back to the placeholder")
    func transferLineNoOtherSideFallsBackToPlaceholder() {
        let transaction = self.transaction(splitAccounts: [(checking, "-5.00"), (checking, "5.00")])
        #expect(registerTransferLine(transaction: transaction, accountGuid: checking, accountNames: [:]) == splitTransactionPlaceholder)
    }

    // MARK: Split-detail expansion per style

    @Test("Basic Ledger never expands a transaction's splits")
    func basicLedgerNeverExpands() {
        #expect(!registerShouldShowSplitDetail(style: .basicLedger, transactionGuid: guid("9"), cursorGuid: guid("9")))
        #expect(!registerShouldShowSplitDetail(style: .basicLedger, transactionGuid: guid("9"), cursorGuid: nil))
    }

    @Test("Auto-Split expands only the cursor row")
    func autoSplitExpandsOnlyCursor() {
        #expect(registerShouldShowSplitDetail(style: .autoSplit, transactionGuid: guid("9"), cursorGuid: guid("9")))
        #expect(!registerShouldShowSplitDetail(style: .autoSplit, transactionGuid: guid("9"), cursorGuid: guid("8")))
        #expect(!registerShouldShowSplitDetail(style: .autoSplit, transactionGuid: guid("9"), cursorGuid: nil))
    }

    @Test("Transaction Journal always expands every row")
    func transactionJournalAlwaysExpands() {
        #expect(registerShouldShowSplitDetail(style: .transactionJournal, transactionGuid: guid("9"), cursorGuid: nil))
        #expect(registerShouldShowSplitDetail(style: .transactionJournal, transactionGuid: guid("9"), cursorGuid: guid("1")))
    }

    @Test("split detail rows are every split other than this account's own")
    func splitDetailRowsExcludeOwnAccount() {
        let transaction = self.transaction(
            splitAccounts: [(checking, "-20.00"), (groceries, "14.00"), (dining, "6.00")]
        )
        let detail = registerSplitDetailRows(transaction: transaction, accountGuid: checking)
        #expect(detail.map(\.accountGuid) == [groceries, dining])
    }

    // MARK: Register style display names (GnuCash's own three style names)

    @Test("the three real GnuCash register styles have their own display names")
    func styleDisplayNames() {
        #expect(RegisterStyle.basicLedger.displayName == "Basic Ledger")
        #expect(RegisterStyle.autoSplit.displayName == "Auto-Split")
        #expect(RegisterStyle.transactionJournal.displayName == "Transaction Journal")
        #expect(RegisterStyle.allCases.count == 3)
    }

    // MARK: Register rows + running balance

    @Test("register rows are sorted by date with a running balance accumulated in order")
    func registerRowsRunningBalance() throws {
        let t1 = StoredTransaction(
            guid: guid("1"), date: "2026-11-01", description: "Paycheck",
            splits: [
                StoredSplit(accountGuid: checking, value: money("1000.00"), guid: guid("a")),
                StoredSplit(accountGuid: groceries, value: money("-1000.00"), guid: guid("b")),
            ]
        )
        let t2 = StoredTransaction(
            guid: guid("2"), date: "2026-11-02", description: "Groceries",
            splits: [
                StoredSplit(accountGuid: checking, value: money("-40.00"), guid: guid("c")),
                StoredSplit(accountGuid: groceries, value: money("40.00"), guid: guid("d")),
            ]
        )
        let rows = try registerRows(transactions: [t2, t1], accountGuid: checking)
        #expect(rows.map(\.date) == ["2026-11-01", "2026-11-02"])
        #expect(try rows[0].runningBalance.formatted(fraction: 100) == "1000.00")
        #expect(try rows[1].runningBalance.formatted(fraction: 100) == "960.00")
    }

    @Test("a voided transaction's zeroed split still contributes a (zero-value) row, not a crash or a skip")
    func registerRowsIncludeVoidedTransactions() throws {
        let voided = StoredTransaction(
            guid: guid("5"), date: "2026-11-03", description: "Oops",
            splits: [
                StoredSplit(accountGuid: checking, value: .zero, guid: guid("e"), reconcileState: "v"),
                StoredSplit(accountGuid: groceries, value: .zero, guid: guid("f"), reconcileState: "v"),
            ],
            voided: true,
            voidReason: "Entered twice"
        )
        let rows = try registerRows(transactions: [voided], accountGuid: checking)
        #expect(rows.count == 1)
        #expect(rows[0].voided)
        #expect(rows[0].voidReason == "Entered twice")
        #expect(rows[0].value == .zero)
    }

    // MARK: Summary bar (Present / Cleared / Reconciled / Projected Minimum)

    @Test("Present balance only includes transactions on or before the as-of date")
    func summaryPresentBalance() throws {
        let past = StoredTransaction(
            guid: guid("1"), date: "2026-11-01", description: "Past",
            splits: [
                StoredSplit(accountGuid: checking, value: money("100.00"), guid: guid("a")),
                StoredSplit(accountGuid: groceries, value: money("-100.00"), guid: guid("b")),
            ]
        )
        let future = StoredTransaction(
            guid: guid("2"), date: "2026-12-15", description: "Future rent",
            splits: [
                StoredSplit(accountGuid: checking, value: money("-50.00"), guid: guid("c")),
                StoredSplit(accountGuid: groceries, value: money("50.00"), guid: guid("d")),
            ]
        )
        let summary = try registerSummary(transactions: [past, future], accountGuid: checking, asOf: "2026-12-01")
        #expect(try summary.present.formatted(fraction: 100) == "100.00")
    }

    @Test("Cleared and Reconciled totals ignore the as-of date entirely -- they track reconcile status, not timing")
    func summaryClearedAndReconciledIgnoreDate() throws {
        let clearedFuture = StoredTransaction(
            guid: guid("1"), date: "2026-12-20", description: "Future but cleared",
            splits: [
                StoredSplit(accountGuid: checking, value: money("30.00"), guid: guid("a"), reconcileState: "c"),
                StoredSplit(accountGuid: groceries, value: money("-30.00"), guid: guid("b"), reconcileState: "c"),
            ]
        )
        let reconciledPast = StoredTransaction(
            guid: guid("2"), date: "2026-10-01", description: "Reconciled",
            splits: [
                StoredSplit(accountGuid: checking, value: money("70.00"), guid: guid("c"), reconcileState: "y"),
                StoredSplit(accountGuid: groceries, value: money("-70.00"), guid: guid("d"), reconcileState: "y"),
            ]
        )
        let summary = try registerSummary(
            transactions: [clearedFuture, reconciledPast], accountGuid: checking, asOf: "2026-11-01"
        )
        #expect(try summary.cleared.formatted(fraction: 100) == "100.00")
        #expect(try summary.reconciled.formatted(fraction: 100) == "70.00")
        #expect(try summary.present.formatted(fraction: 100) == "70.00")
    }

    @Test("Projected Minimum dips below Present when a future outflow precedes a later future inflow")
    func summaryProjectedMinimumDips() throws {
        let today = StoredTransaction(
            guid: guid("1"), date: "2026-12-01", description: "Balance today",
            splits: [
                StoredSplit(accountGuid: checking, value: money("100.00"), guid: guid("a")),
                StoredSplit(accountGuid: groceries, value: money("-100.00"), guid: guid("b")),
            ]
        )
        let futureRent = StoredTransaction(
            guid: guid("2"), date: "2026-12-05", description: "Rent",
            splits: [
                StoredSplit(accountGuid: checking, value: money("-150.00"), guid: guid("c")),
                StoredSplit(accountGuid: groceries, value: money("150.00"), guid: guid("d")),
            ]
        )
        let futurePaycheck = StoredTransaction(
            guid: guid("3"), date: "2026-12-15", description: "Paycheck",
            splits: [
                StoredSplit(accountGuid: checking, value: money("200.00"), guid: guid("e")),
                StoredSplit(accountGuid: groceries, value: money("-200.00"), guid: guid("f")),
            ]
        )
        let summary = try registerSummary(
            transactions: [today, futureRent, futurePaycheck], accountGuid: checking, asOf: "2026-12-01"
        )
        #expect(try summary.present.formatted(fraction: 100) == "100.00")
        #expect(try summary.projectedMinimum.formatted(fraction: 100) == "-50.00")
    }

    @Test("Projected Minimum never exceeds Present when every future movement is non-negative")
    func summaryProjectedMinimumNeverAboveStart() throws {
        let today = StoredTransaction(
            guid: guid("1"), date: "2026-12-01", description: "Balance today",
            splits: [
                StoredSplit(accountGuid: checking, value: money("100.00"), guid: guid("a")),
                StoredSplit(accountGuid: groceries, value: money("-100.00"), guid: guid("b")),
            ]
        )
        let futureDeposit = StoredTransaction(
            guid: guid("2"), date: "2026-12-10", description: "Deposit",
            splits: [
                StoredSplit(accountGuid: checking, value: money("50.00"), guid: guid("c")),
                StoredSplit(accountGuid: groceries, value: money("-50.00"), guid: guid("d")),
            ]
        )
        let summary = try registerSummary(
            transactions: [today, futureDeposit], accountGuid: checking, asOf: "2026-12-01"
        )
        #expect(try summary.projectedMinimum.formatted(fraction: 100) == "100.00")
    }
}
