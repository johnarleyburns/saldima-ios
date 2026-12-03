// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

/// The top-level "Reconcile" tab (mockup-fidelity audit, issue 1): goes
/// straight to the Reconcile screen for some account, exactly like the
/// approved mockup's own `data-tab="reconcile"` -> straight to the panel
/// model -- never an intermediate account-picker *list* reached via a
/// dismissable sheet, which is what this screen used to be and which the
/// owner explicitly reported as unwanted ("the main screen is just a list
/// of accounts I don't want that"). `ReconcileView` is now a pure content
/// view with no `NavigationStack` or dismiss semantics of its own; this
/// view owns the stack and the currently-selected account, mirroring how
/// `AccountsView`/`InvoicesView`/`ReceiptsView` each own their own
/// top-level stack.
///
/// The account being reconciled is switched from *within* this same
/// top-level screen by tapping its breadcrumb line (`ReconcileView`'s
/// `onChangeAccount`), which presents `ReconcileAccountPickerSheet` --
/// never by leaving the Reconcile tab.
///
/// Remembers the last account picked (`AppStorage`, the same pattern
/// `AccountsView` already uses for `saldima.collapsedAccounts`) so
/// returning to this tab later goes back to it. There is no pre-existing
/// "last reconciled account" concept anywhere else in this app to reuse
/// instead (checked before adding this key); a fresh install, or a
/// remembered account that no longer exists or is no longer reconcilable,
/// falls back to `defaultReconcileAccount` (first reconcilable BANK or
/// CREDIT account).
struct ReconcileTabView: View {
    let session: BookSession
    @AppStorage("saldima.reconcile.lastAccountGuid") private var lastAccountGuidRaw = ""
    @State private var account: Account?
    @State private var showingAccountPicker = false

    var body: some View {
        NavigationStack {
            Group {
                if !session.isOpen {
                    ContentUnavailableView(
                        "No book open",
                        systemImage: "book.closed",
                        description: Text("Open a book from the Accounts tab to reconcile an account.")
                    )
                } else if let account {
                    ReconcileView(
                        session: session,
                        account: account,
                        onChangeAccount: { showingAccountPicker = true }
                    )
                } else {
                    ContentUnavailableView(
                        "No accounts yet",
                        systemImage: "building.columns",
                        description: Text("Add an account from the Accounts tab first.")
                    )
                }
            }
            .navigationTitle("Reconcile")
            .navigationBarTitleDisplayMode(.inline)
            .task { resolveAccountIfNeeded() }
            .onChange(of: session.accounts) { _, _ in resolveAccountIfNeeded() }
            .sheet(isPresented: $showingAccountPicker) {
                ReconcileAccountPickerSheet(session: session, selected: account) { chosen in
                    account = chosen
                    lastAccountGuidRaw = chosen.guid.rawValue
                }
            }
        }
    }

    /// Keeps `account` pointing at a real, still-reconcilable account
    /// whenever the book's accounts change (initial load, a new account
    /// created/deleted/edited elsewhere): refreshes the currently-picked
    /// account in place if it's still valid, otherwise falls back to the
    /// remembered last-picked guid, otherwise `defaultReconcileAccount`.
    private func resolveAccountIfNeeded() {
        if let account, let fresh = findAccount(account.guid, in: session.accounts), fresh.isReconcilable {
            self.account = fresh
            return
        }
        if let lastGuid = Guid(lastAccountGuidRaw),
           let remembered = findAccount(lastGuid, in: session.accounts),
           remembered.isReconcilable {
            account = remembered
            return
        }
        account = defaultReconcileAccount(in: session.accounts)
        if let account {
            lastAccountGuidRaw = account.guid.rawValue
        }
    }
}

/// The breadcrumb's account switcher (issue 1): a plain list of every
/// reconcilable account, exactly the same `isReconcilable` filter
/// `ReconcileTabView` used to apply to its own now-removed picker list,
/// so switching accounts offers exactly the same candidates reaching
/// Reconcile always has.
private struct ReconcileAccountPickerSheet: View {
    let session: BookSession
    let selected: Account?
    let onPick: (Account) -> Void

    @Environment(\.dismiss) private var dismiss

    private struct Row: Identifiable {
        let account: Account
        let depth: Int
        var id: Guid { account.guid }
    }

    private var rows: [Row] {
        func walk(_ nodes: [Account], depth: Int) -> [Row] {
            nodes.flatMap { node -> [Row] in
                var result: [Row] = []
                if node.isReconcilable {
                    result.append(Row(account: node, depth: depth))
                }
                result += walk(node.children, depth: depth + 1)
                return result
            }
        }
        return walk(session.accounts, depth: 0)
    }

    var body: some View {
        NavigationStack {
            Group {
                if rows.isEmpty {
                    ContentUnavailableView(
                        "No accounts yet",
                        systemImage: "building.columns",
                        description: Text("Add an account from the Accounts tab first.")
                    )
                } else {
                    List(rows) { row in
                        Button {
                            onPick(row.account)
                            dismiss()
                        } label: {
                            HStack {
                                Text(String(repeating: "  ", count: row.depth) + row.account.name)
                                Spacer()
                                if row.account.guid == selected?.guid {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("reconcile.account.\(row.account.guid.rawValue)")
                    }
                }
            }
            .navigationTitle("Choose account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    ReconcileTabView(session: BookSession())
}
