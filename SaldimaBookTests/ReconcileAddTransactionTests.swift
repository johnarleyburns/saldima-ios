// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `ReconcileView`'s redesigned "Add transaction" mini-form: the account
/// being reconciled is always fixed (never a pickable field), so posting
/// it only ever needs one counter-account split. `reconcileAddTransactionSplits`
/// is the pure, portable core of that construction -- the sign convention
/// it encodes (debit is always a positive raw split value, credit always
/// negative, independent of account type) is `BookSession.post`'s own
/// documented contract ("each a signed amount (debit positive, credit
/// negative)"), not a guess.
@Suite("Reconcile add-transaction split construction")
struct ReconcileAddTransactionTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    @Test("a BANK account: the debit-direction label (Deposit) posts a positive amount to the fixed account")
    func bankDeposit() throws {
        let account = guid("1")
        let counter = guid("2")
        let splits = reconcileAddTransactionSplits(
            account: account, counterAccount: counter,
            magnitude: try Money.parseHalfUp("100.00", fraction: 100), isDebit: true
        )
        #expect(splits.count == 2)
        #expect(splits[0].account == account)
        #expect(try splits[0].amount.formatted(fraction: 100) == "100.00")
        #expect(splits[1].account == counter)
        #expect(try splits[1].amount.formatted(fraction: 100) == "-100.00")
        #expect(try Money.add(splits[0].amount, splits[1].amount) == .zero)
    }

    @Test("a BANK account: the credit-direction label (Withdrawal) posts a negative amount to the fixed account")
    func bankWithdrawal() throws {
        let account = guid("1")
        let counter = guid("2")
        let splits = reconcileAddTransactionSplits(
            account: account, counterAccount: counter,
            magnitude: try Money.parseHalfUp("50.00", fraction: 100), isDebit: false
        )
        #expect(try splits[0].amount.formatted(fraction: 100) == "-50.00")
        #expect(try splits[1].amount.formatted(fraction: 100) == "50.00")
        #expect(try Money.add(splits[0].amount, splits[1].amount) == .zero)
    }

    @Test("a CREDIT account: the debit-direction label (Payment) still posts a positive amount to the fixed account -- debit is always positive, regardless of account type")
    func creditPayment() throws {
        let account = guid("3")
        let counter = guid("4")
        let splits = reconcileAddTransactionSplits(
            account: account, counterAccount: counter,
            magnitude: try Money.parseHalfUp("75.00", fraction: 100), isDebit: true
        )
        #expect(try splits[0].amount.formatted(fraction: 100) == "75.00")
        #expect(try splits[1].amount.formatted(fraction: 100) == "-75.00")
        #expect(try Money.add(splits[0].amount, splits[1].amount) == .zero)
    }

    @Test("a CREDIT account: the credit-direction label (Charge) posts a negative amount to the fixed account")
    func creditCharge() throws {
        let account = guid("3")
        let counter = guid("4")
        let splits = reconcileAddTransactionSplits(
            account: account, counterAccount: counter,
            magnitude: try Money.parseHalfUp("30.00", fraction: 100), isDebit: false
        )
        #expect(try splits[0].amount.formatted(fraction: 100) == "-30.00")
        #expect(try splits[1].amount.formatted(fraction: 100) == "30.00")
        #expect(try Money.add(splits[0].amount, splits[1].amount) == .zero)
    }

    @Test("a stray negative sign typed into the amount field never flips the chosen direction -- only the magnitude is used")
    func negativeTypedMagnitudeIsNormalized() throws {
        let account = guid("1")
        let counter = guid("2")
        let splits = reconcileAddTransactionSplits(
            account: account, counterAccount: counter,
            magnitude: try Money.parseHalfUp("-20.00", fraction: 100), isDebit: true
        )
        #expect(try splits[0].amount.formatted(fraction: 100) == "20.00")
        #expect(try splits[1].amount.formatted(fraction: 100) == "-20.00")
    }
}
