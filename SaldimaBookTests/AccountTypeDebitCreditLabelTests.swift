// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Desktop GnuCash's real per-account-type register labels
/// (`gnc_acct_debit_strs`/`gnc_acct_credit_strs` in
/// `gnucash/gnome-utils/gnc-ui-util.c`), ported verbatim -- used by
/// `ReconcileView`'s redesigned "Add transaction" direction control so a
/// BANK account reads "Deposit"/"Withdrawal" instead of generic
/// "Debit"/"Credit". The "debit" label is always the direction that
/// *increases* this account type's natural (positive split value)
/// balance; "credit" is the direction that decreases it. This mirrors
/// `AccountType.displayName`'s own doc comment: the stored `rawValue`
/// never changes, only the presentation strings do.
@Suite("AccountType debit/credit direction labels")
struct AccountTypeDebitCreditLabelTests {
    @Test(
        "matches desktop GnuCash's gnc_acct_debit_strs/gnc_acct_credit_strs for every case this app models",
        arguments: [
            (AccountType.bank, "Deposit", "Withdrawal"),
            (AccountType.cash, "Receive", "Spend"),
            (AccountType.credit, "Payment", "Charge"),
            (AccountType.asset, "Increase", "Decrease"),
            (AccountType.liability, "Decrease", "Increase"),
            (AccountType.payable, "Payment", "Bill"),
            (AccountType.receivable, "Invoice", "Payment"),
            (AccountType.equity, "Decrease", "Increase"),
            (AccountType.income, "Charge", "Income"),
            (AccountType.expense, "Expense", "Rebate"),
        ]
    )
    func labelsMatchDesktopGnuCash(triple: (AccountType, String, String)) {
        #expect(triple.0.debitLabel == triple.1)
        #expect(triple.0.creditLabel == triple.2)
    }

    @Test("an unrecognized raw type code falls back to plain Debit/Credit instead of crashing")
    func unknownTypeFallsBackToFormalLabels() {
        #expect(AccountType.debitLabel(forRawValue: "TRADING") == "Debit")
        #expect(AccountType.creditLabel(forRawValue: "SOME_FUTURE_TYPE") == "Credit")
    }

    @Test("raw-value lookups agree with the typed enum for every known case")
    func rawValueLookupAgreesWithEnum() {
        for type in AccountType.allCases {
            #expect(AccountType.debitLabel(forRawValue: type.rawValue) == type.debitLabel)
            #expect(AccountType.creditLabel(forRawValue: type.rawValue) == type.creditLabel)
        }
    }
}
