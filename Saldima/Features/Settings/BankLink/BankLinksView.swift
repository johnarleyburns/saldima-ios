// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

/// Settings -> "Linked bank accounts": list existing SimpleFIN links (the
/// first "list of connected items" pattern in Settings), a "Link a bank
/// account" entry point, and per-link "Unlink". "Sync now" and the actual
/// transaction sync land in a follow-up PR, wired into
/// `ImportStatementView`; this screen only manages the links themselves.
struct BankLinksView: View {
    let session: BookSession
    @State private var manager = BankLinkManager()
    @State private var linking = false

    var body: some View {
        Group {
            if manager.links.isEmpty {
                ContentUnavailableView {
                    Label("No linked bank accounts", systemImage: "building.columns")
                } description: {
                    Text(
                        "Link a bank account through SimpleFIN to sync transactions, instead of importing a statement file by hand."
                    )
                } actions: {
                    Button("Link a bank account") { linking = true }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("bankLinks.link.empty")
                }
            } else {
                List {
                    if let lastError = manager.lastError {
                        Section {
                            Text(lastError).foregroundStyle(.red)
                        }
                    }
                    Section {
                        ForEach(manager.links) { link in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.label)
                                    .font(.body)
                                Text(targetAccountName(link.targetAccountGuid))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(link.lastSyncedAt.map { "Last synced \($0)" } ?? "Never synced")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Unlink", role: .destructive) {
                                    manager.unlink(link)
                                }
                            }
                            .accessibilityIdentifier("bankLinks.row.\(link.id)")
                        }
                    }
                }
            }
        }
        .navigationTitle("Linked bank accounts")
        .toolbar {
            if !manager.links.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        linking = true
                    } label: {
                        Label("Link a bank account", systemImage: "plus")
                    }
                    .accessibilityIdentifier("bankLinks.link")
                }
            }
        }
        .sheet(isPresented: $linking) {
            LinkBankAccountView(session: session, manager: manager)
        }
    }

    private func targetAccountName(_ guid: Guid) -> String {
        session.bankAccountOptions().first { $0.guid == guid }?.name ?? "Unknown account"
    }
}

#Preview {
    NavigationStack {
        BankLinksView(session: BookSession())
    }
}
