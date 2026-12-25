// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

private func account(type: String, placeholder: Bool = false) -> Account {
    Account(
        guid: Guid(String(repeating: "1", count: 32))!,
        name: "Test Account",
        accountType: type,
        parentGuid: nil,
        hidden: false,
        placeholder: placeholder
    )
}

/// `Account.isReconcilable` is the one portable, testable piece of "jump
/// straight into Reconcile -- or, since the mockup-fidelity audit, a
/// register -- from the Accounts screen" (the rest is SwiftUI-only, same
/// device-verification carve-out as every other View-level change in this
/// app). It mirrors `ReconcileTabView`'s own pre-existing row filter
/// exactly (`accountType != "ROOT" && !placeholder`) -- this gives
/// `AccountsView`'s "Reconcile" swipe action, `AccountsView`'s own primary
/// row tap (open `RegisterView` vs. keep the existing expand/collapse),
/// and `ReconcileTabView`'s account list one shared, tested definition of
/// "an account that actually has a register of its own," instead of three
/// copies that could silently drift apart.
@Suite("Account.isReconcilable")
struct AccountReconcilableTests {
    @Test("a normal posting account (e.g. a bank account) is reconcilable")
    func normalAccountIsReconcilable() {
        #expect(account(type: "BANK").isReconcilable)
        #expect(account(type: "CREDIT").isReconcilable)
        #expect(account(type: "EXPENSE").isReconcilable)
    }

    @Test("the book's own ROOT account is never reconcilable")
    func rootIsNotReconcilable() {
        #expect(!account(type: "ROOT").isReconcilable)
    }

    @Test("a placeholder account (no postings of its own) is never reconcilable")
    func placeholderIsNotReconcilable() {
        #expect(!account(type: "BANK", placeholder: true).isReconcilable)
    }

    @Test("a placeholder ROOT account stays excluded for either reason")
    func placeholderRootIsNotReconcilable() {
        #expect(!account(type: "ROOT", placeholder: true).isReconcilable)
    }
}
