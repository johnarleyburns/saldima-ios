// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

/// Picks which account's register to open -- `RegisterView` is now a real,
/// per-account GnuCash ledger (Balance column, summary dock, etc.), so it
/// needs an account the way `ReconcileView` already does, and this is
/// where that account gets chosen from `AccountsView`'s top-level
/// "Register" menu item.
///
/// Also carries the "check on open" due/soon-due scheduled-instance
/// review (Approve/Skip) that used to live inline in the old, book-wide
/// `RegisterView` -- moved here, not dropped, since it was never
/// account-specific to begin with and this screen is this feature's new
/// top-level entry point.
struct RegisterAccountPickerView: View {
    let session: BookSession
    @State private var selected: Account?

    private struct Row: Identifiable {
        let account: Account
        let depth: Int
        var id: Guid { account.guid }
    }

    private var rows: [Row] {
        func walk(_ nodes: [Account], depth: Int) -> [Row] {
            nodes.flatMap { node -> [Row] in
                var result: [Row] = []
                if node.accountType != "ROOT" && !node.placeholder {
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
                if !session.isOpen {
                    ContentUnavailableView(
                        "No book open",
                        systemImage: "book.closed",
                        description: Text("Open a book from the Accounts tab to view a register.")
                    )
                } else if rows.isEmpty && session.dueScheduledInstances.isEmpty {
                    ContentUnavailableView(
                        "No accounts yet",
                        systemImage: "building.columns",
                        description: Text("Add an account from the Accounts tab first.")
                    )
                } else {
                    List {
                        if !session.dueScheduledInstances.isEmpty {
                            Section("Scheduled") {
                                ForEach(session.dueScheduledInstances) { instance in
                                    dueInstanceRow(instance)
                                }
                            }
                        }
                        Section {
                            ForEach(rows) { row in
                                Button {
                                    selected = row.account
                                } label: {
                                    Text(String(repeating: "  ", count: row.depth) + row.account.name)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.primary)
                                .accessibilityIdentifier("register.account.\(row.account.guid.rawValue)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Register")
            .sheet(item: $selected) { account in
                NavigationStack {
                    RegisterView(session: session, account: account)
                }
            }
        }
    }

    /// "Check on open"'s review surface: a due or soon-due scheduled
    /// instance. `needsApproval`/`reminder` offer Approve/Skip (skip is
    /// permanent -- there is no deferred/postponed list); `autoPostNotify`
    /// is display-only, since it has already been posted automatically.
    @ViewBuilder
    private func dueInstanceRow(_ instance: DueScheduledInstance) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(instance.name)
                    .font(.subheadline.bold())
                Text(dueInstanceLabel(instance))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if instance.action == .needsApproval || instance.action == .reminder {
                Button("Approve") {
                    Task { await session.approve(instance) }
                }
                .buttonStyle(.bordered)
                Button("Skip") {
                    Task { await session.skip(instance) }
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }
        }
    }

    private func dueInstanceLabel(_ instance: DueScheduledInstance) -> String {
        switch instance.action {
        case .autoPost, .autoPostNotify:
            return "Posted automatically on \(instance.date)"
        case .needsApproval:
            return "Due \(instance.date)"
        case .reminder:
            return "Coming up \(instance.date)"
        }
    }
}

#Preview {
    RegisterAccountPickerView(session: BookSession())
}
