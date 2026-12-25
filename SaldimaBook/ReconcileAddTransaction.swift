// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// `ReconcileView`'s "Add transaction" mini-form, redesigned so the
/// account being reconciled is always implicit/fixed -- never a pickable
/// field, which is exactly what let the old two-independent-account-picker
/// form post a self-referencing or duplicate-account split. With the
/// account fixed, the form only needs one counter-account and one amount,
/// plus a direction control labeled with `AccountType.debitLabel`/
/// `creditLabel` (e.g. "Deposit"/"Withdrawal" for a BANK account).
///
/// The sign convention here is the universal GnuCash ledger one, not a
/// per-account-type guess: a debit is always a positive raw split value
/// and a credit always negative, regardless of account type -- confirmed
/// by `BookSession.post`'s own doc comment ("each a signed amount (debit
/// positive, credit negative)"). What *changes* per account type is only
/// which friendly word means "debit" and which means "credit"
/// (`AccountType.debitLabel`/`creditLabel`), never which raw sign "debit"
/// itself carries.
///
/// `magnitude`'s own sign is ignored (normalized to positive first) so a
/// stray "-" typed into the amount field can never silently flip the
/// direction the user explicitly chose with the direction control.
public func reconcileAddTransactionSplits(
    account: Guid,
    counterAccount: Guid,
    magnitude: Money,
    isDebit: Bool
) -> [(account: Guid, amount: Money)] {
    let positiveMagnitude = magnitude.num < 0 ? magnitude.negated() : magnitude
    let accountAmount = isDebit ? positiveMagnitude : positiveMagnitude.negated()
    return [
        (account: account, amount: accountAmount),
        (account: counterAccount, amount: accountAmount.negated()),
    ]
}
