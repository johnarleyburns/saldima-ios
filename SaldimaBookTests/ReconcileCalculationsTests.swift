// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// The Reconcile window's own arithmetic, pulled out of `ReconcileView` so
/// it's testable without a device: Starting Balance (desktop GnuCash
/// computes this from already-reconciled splits, never a stored
/// "opening balance" field), the Funds In / Funds Out split, and the
/// Difference figure that gates "Finish" exactly the way GnuCash's own
/// Reconcile window does (it must land on exactly 0.00).
@Suite("Reconcile calculations")
struct ReconcileCalculationsTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    private func money(_ text: String) -> Money {
        try! Money.parseHalfUp(text, fraction: 100)
    }

    private let checking = Guid(String(repeating: "1", count: 32))!
    private let savings = Guid(String(repeating: "2", count: 32))!
    private let groceries = Guid(String(repeating: "3", count: 32))!

    // MARK: Starting balance

    @Test("Starting Balance sums only already-reconciled (y) splits, never cleared or unreconciled ones")
    func startingBalanceOnlyReconciled() throws {
        let reconciled = StoredTransaction(
            guid: guid("1"), date: "2026-10-01", description: "Old deposit",
            splits: [
                StoredSplit(accountGuid: checking, value: money("500.00"), guid: guid("a"), reconcileState: "y"),
                StoredSplit(accountGuid: groceries, value: money("-500.00"), guid: guid("b"), reconcileState: "y"),
            ]
        )
        let cleared = StoredTransaction(
            guid: guid("2"), date: "2026-11-01", description: "Not yet finished",
            splits: [
                StoredSplit(accountGuid: checking, value: money("40.00"), guid: guid("c"), reconcileState: "c"),
                StoredSplit(accountGuid: groceries, value: money("-40.00"), guid: guid("d"), reconcileState: "c"),
            ]
        )
        let balance = try reconcileStartingBalance(
            transactions: [reconciled, cleared], accountGuids: [checking]
        )
        #expect(try balance.formatted(fraction: 100) == "500.00")
    }

    @Test("Starting Balance includes sub-accounts only when their guids are passed in")
    func startingBalanceIncludesRequestedSubaccounts() throws {
        let checkingReconciled = StoredTransaction(
            guid: guid("1"), date: "2026-10-01", description: "Checking",
            splits: [
                StoredSplit(accountGuid: checking, value: money("100.00"), guid: guid("a"), reconcileState: "y"),
                StoredSplit(accountGuid: groceries, value: money("-100.00"), guid: guid("b"), reconcileState: "y"),
            ]
        )
        let savingsReconciled = StoredTransaction(
            guid: guid("2"), date: "2026-10-02", description: "Savings",
            splits: [
                StoredSplit(accountGuid: savings, value: money("200.00"), guid: guid("c"), reconcileState: "y"),
                StoredSplit(accountGuid: groceries, value: money("-200.00"), guid: guid("d"), reconcileState: "y"),
            ]
        )
        let onlyChecking = try reconcileStartingBalance(
            transactions: [checkingReconciled, savingsReconciled], accountGuids: [checking]
        )
        #expect(try onlyChecking.formatted(fraction: 100) == "100.00")
        let both = try reconcileStartingBalance(
            transactions: [checkingReconciled, savingsReconciled], accountGuids: [checking, savings]
        )
        #expect(try both.formatted(fraction: 100) == "300.00")
    }

    @Test("reconcileAccountGuids excludes sub-accounts unless includeSubaccounts is true")
    func accountGuidsToggle() {
        let child = Account(
            guid: savings, name: "Savings", accountType: "BANK", parentGuid: checking, hidden: false, placeholder: false
        )
        let parent = Account(
            guid: checking, name: "Checking", accountType: "BANK", parentGuid: nil, hidden: false, placeholder: false,
            children: [child]
        )
        #expect(reconcileAccountGuids(parent, includeSubaccounts: false) == [checking])
        #expect(reconcileAccountGuids(parent, includeSubaccounts: true) == [checking, savings])
    }

    // MARK: Candidate rows / Funds In vs Funds Out

    @Test("candidate rows exclude already-reconciled and voided splits, and anything after the statement date")
    func candidateRowsFiltering() {
        let reconciled = StoredSplit(accountGuid: checking, value: money("10.00"), guid: guid("a"), reconcileState: "y")
        let voided = StoredSplit(accountGuid: checking, value: .zero, guid: guid("b"), reconcileState: "v")
        let eligible = StoredSplit(accountGuid: checking, value: money("20.00"), guid: guid("c"), reconcileState: "c")
        let future = StoredSplit(accountGuid: checking, value: money("30.00"), guid: guid("d"), reconcileState: "n")
        let transactions = [
            StoredTransaction(guid: guid("1"), date: "2026-11-01", description: "A", splits: [reconciled]),
            StoredTransaction(guid: guid("2"), date: "2026-11-02", description: "B", splits: [voided]),
            StoredTransaction(guid: guid("3"), date: "2026-11-03", description: "C", splits: [eligible]),
            StoredTransaction(guid: guid("4"), date: "2026-12-15", description: "D", splits: [future]),
        ]
        let rows = reconcileCandidateRows(transactions: transactions, accountGuids: [checking], statementDate: "2026-11-30")
        #expect(rows.count == 1)
        #expect(rows[0].description == "C")
    }

    @Test("a cleared (c) candidate arrives pre-checked; a plain unreconciled (n) one does not")
    func candidateRowsPrecheckedState() {
        let cleared = StoredSplit(accountGuid: checking, value: money("20.00"), guid: guid("a"), reconcileState: "c")
        let plain = StoredSplit(accountGuid: checking, value: money("30.00"), guid: guid("b"), reconcileState: "n")
        let transactions = [
            StoredTransaction(guid: guid("1"), date: "2026-11-01", description: "Cleared", splits: [cleared]),
            StoredTransaction(guid: guid("2"), date: "2026-11-02", description: "Plain", splits: [plain]),
        ]
        let rows = reconcileCandidateRows(transactions: transactions, accountGuids: [checking], statementDate: "2026-11-30")
        #expect(rows.first { $0.description == "Cleared" }?.isPrechecked == true)
        #expect(rows.first { $0.description == "Plain" }?.isPrechecked == false)
    }

    @Test("Funds In holds non-negative splits, Funds Out holds negative ones")
    func fundsInOutSplit() {
        let deposit = ReconcileRow(transactionGuid: guid("1"), splitGuid: guid("a"), date: "2026-11-01", description: "Paycheck", value: money("500.00"))
        let withdrawal = ReconcileRow(transactionGuid: guid("2"), splitGuid: guid("b"), date: "2026-11-02", description: "Rent", value: money("-200.00"))
        let panes = reconcilePanes([deposit, withdrawal])
        #expect(panes.fundsIn.map(\.description) == ["Paycheck"])
        #expect(panes.fundsOut.map(\.description) == ["Rent"])
    }

    /// Regression for the mockup-fidelity audit's "Funds In and Funds Out
    /// show identical data" report: real bank-feed boilerplate (e.g. an
    /// Airbnb payout's own fixed "AIRBNB PAYMENTS DES:...SID:..." text)
    /// can legitimately repeat verbatim across two splits that differ
    /// only in sign and amount. This pins that `reconcilePanes` keeps
    /// such splits apart by sign and never merges, drops, or swaps their
    /// values -- so if anyone ever introduces a real sign-classification
    /// bug here (the one thing the owner's report could *not* rule out
    /// from a static read alone), this test catches it even when two rows
    /// happen to share one description string, matching what the owner
    /// actually saw on screen.
    @Test("rows that share identical boilerplate description text still land in the correct pane by sign, with the correct distinct amounts")
    func fundsInOutSplitWithIdenticalDescriptions() {
        let boilerplate = "AIRBNB PAYMENTS DES:4J4L-BLETS SID:M-MUO?"
        let payout = ReconcileRow(
            transactionGuid: guid("1"), splitGuid: guid("a"), date: "2026-11-01",
            description: boilerplate, value: money("842.17")
        )
        let fee = ReconcileRow(
            transactionGuid: guid("2"), splitGuid: guid("b"), date: "2026-11-02",
            description: boilerplate, value: money("-15.00")
        )
        let panes = reconcilePanes([payout, fee])
        #expect(panes.fundsIn.map(\.splitGuid) == [guid("a")])
        #expect(panes.fundsIn.map(\.value) == [money("842.17")])
        #expect(panes.fundsOut.map(\.splitGuid) == [guid("b")])
        #expect(panes.fundsOut.map(\.value) == [money("-15.00")])
    }

    // MARK: Default account / lookup / breadcrumb (top-level Reconcile tab)

    @Test("defaultReconcileAccount prefers the first reconcilable BANK or CREDIT account over other reconcilable types")
    func defaultReconcileAccountPrefersBankOrCredit() {
        let expenseChild = Account(guid: guid("4"), name: "Groceries", accountType: "EXPENSE", parentGuid: nil, hidden: false, placeholder: false)
        let creditChild = Account(guid: guid("5"), name: "Visa", accountType: "CREDIT", parentGuid: nil, hidden: false, placeholder: false)
        let assets = Account(
            guid: guid("1"), name: "Assets", accountType: "ASSET", parentGuid: nil, hidden: false, placeholder: true,
            children: [expenseChild, creditChild]
        )
        #expect(defaultReconcileAccount(in: [assets])?.guid == creditChild.guid)
    }

    @Test("defaultReconcileAccount falls back to the first reconcilable account of any type when there's no BANK or CREDIT account")
    func defaultReconcileAccountFallsBackToAnyReconcilable() {
        let expense = Account(guid: guid("1"), name: "Groceries", accountType: "EXPENSE", parentGuid: nil, hidden: false, placeholder: false)
        #expect(defaultReconcileAccount(in: [expense])?.guid == expense.guid)
    }

    @Test("defaultReconcileAccount is nil when the book has no reconcilable account at all")
    func defaultReconcileAccountNilWhenNoneReconcilable() {
        let root = Account(guid: guid("1"), name: "Root", accountType: "ROOT", parentGuid: nil, hidden: false, placeholder: false)
        let placeholder = Account(guid: guid("2"), name: "Assets", accountType: "ASSET", parentGuid: nil, hidden: false, placeholder: true)
        #expect(defaultReconcileAccount(in: [root, placeholder]) == nil)
    }

    @Test("findAccount searches every descendant, not only the top level")
    func findAccountSearchesDescendants() {
        let grandchild = Account(guid: guid("3"), name: "Checking", accountType: "BANK", parentGuid: nil, hidden: false, placeholder: false)
        let child = Account(guid: guid("2"), name: "Current Assets", accountType: "ASSET", parentGuid: nil, hidden: false, placeholder: true, children: [grandchild])
        let root = Account(guid: guid("1"), name: "Assets", accountType: "ASSET", parentGuid: nil, hidden: false, placeholder: true, children: [child])
        #expect(findAccount(guid("3"), in: [root])?.name == "Checking")
        #expect(findAccount(guid("9"), in: [root]) == nil)
    }

    @Test("accountBreadcrumbSegments returns the ancestor path down to the account, skipping the structural ROOT node")
    func accountBreadcrumbSegmentsSkipsRoot() {
        let checking = Account(guid: guid("4"), name: "Checking Account", accountType: "BANK", parentGuid: nil, hidden: false, placeholder: false)
        let currentAssets = Account(guid: guid("3"), name: "Current Assets", accountType: "ASSET", parentGuid: nil, hidden: false, placeholder: true, children: [checking])
        let assets = Account(guid: guid("2"), name: "Assets", accountType: "ASSET", parentGuid: nil, hidden: false, placeholder: true, children: [currentAssets])
        let root = Account(guid: guid("1"), name: "Root", accountType: "ROOT", parentGuid: nil, hidden: false, placeholder: true, children: [assets])
        #expect(accountBreadcrumbSegments(for: guid("4"), in: [root]) == ["Assets", "Current Assets", "Checking Account"])
        #expect(accountBreadcrumbSegments(for: guid("9"), in: [root]) == nil)
    }

    // MARK: Difference / Finish-enablement

    @Test("Difference is Ending Balance minus (Starting Balance plus every checked split)")
    func differenceCalculation() throws {
        let progress = try reconcileProgress(
            startingBalance: money("1000.00"),
            checkedValues: [money("-185.00"), money("-86.42")],
            endingBalance: money("728.58")
        )
        #expect(try progress.reconciledBalance.formatted(fraction: 100) == "728.58")
        #expect(progress.difference == .zero)
        #expect(progress.isBalanced)
    }

    @Test("a nonzero Difference means Finish must stay disabled")
    func differenceNonzeroMeansNotBalanced() throws {
        let progress = try reconcileProgress(
            startingBalance: money("1000.00"),
            checkedValues: [money("-185.00")],
            endingBalance: money("728.58")
        )
        #expect(try progress.difference.formatted(fraction: 100) == "-86.42")
        #expect(!progress.isBalanced)
    }

    @Test("checking nothing still balances when Ending Balance already equals Starting Balance")
    func differenceWithNothingChecked() throws {
        let progress = try reconcileProgress(
            startingBalance: money("500.00"),
            checkedValues: [],
            endingBalance: money("500.00")
        )
        #expect(progress.isBalanced)
    }
}
