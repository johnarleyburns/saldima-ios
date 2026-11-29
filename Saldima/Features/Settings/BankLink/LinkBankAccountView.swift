// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

/// Paste a SimpleFIN Setup Token, claim it, then pick a BANK-type Saldima
/// account for each SimpleFIN account to link (or leave it unlinked). A
/// Setup Token only works once, so the Access URL is already saved to the
/// Keychain by the time this screen shows the account picker -- cancelling
/// here without picking anything discards that now-unused connection.
struct LinkBankAccountView: View {
    private struct ClaimedConnection {
        let connectionId: String
        let accounts: [SimplefinAccount]
    }

    let session: BookSession
    let manager: BankLinkManager

    @Environment(\.dismiss) private var dismiss

    @State private var setupToken = ""
    @State private var isClaiming = false
    @State private var claimed: ClaimedConnection?
    @State private var selections: [String: Guid] = [:]

    var body: some View {
        NavigationStack {
            Form {
                if let claimed {
                    pickerSections(for: claimed)
                } else {
                    tokenSection
                }
                if let lastError = manager.lastError {
                    Section {
                        Text(lastError).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Link a bank account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel() }
                }
                if claimed != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { finish() }
                            .buttonStyle(.glassProminent)
                            .disabled(selections.isEmpty)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var tokenSection: some View {
        Section {
            TextField("Setup token", text: $setupToken, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("linkBankAccount.setupToken")
        } footer: {
            Text("Paste the one-time setup token from your bank's SimpleFIN Bridge setup page. It only works once.")
        }
        Section {
            Button {
                claim()
            } label: {
                if isClaiming {
                    ProgressView()
                } else {
                    Text("Claim")
                }
            }
            .disabled(isClaiming || setupToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("linkBankAccount.claim")
        }
    }

    @ViewBuilder
    private func pickerSections(for claimed: ClaimedConnection) -> some View {
        if claimed.accounts.isEmpty {
            Section {
                Text("SimpleFIN didn't return any accounts for this connection.")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(claimed.accounts, id: \.id) { account in
            Section(account.name) {
                Picker("Saldima account", selection: accountBinding(account.id)) {
                    Text("Don't link").tag(Guid?.none)
                    ForEach(session.bankAccountOptions(), id: \.guid) { option in
                        Text(String(repeating: "  ", count: option.depth) + option.name)
                            .tag(Guid?.some(option.guid))
                    }
                }
            }
        }
    }

    private func accountBinding(_ simplefinAccountId: String) -> Binding<Guid?> {
        Binding(
            get: { selections[simplefinAccountId] },
            set: { newValue in
                if let newValue {
                    selections[simplefinAccountId] = newValue
                } else {
                    selections.removeValue(forKey: simplefinAccountId)
                }
            }
        )
    }

    private func claim() {
        isClaiming = true
        manager.lastError = nil
        let token = setupToken
        Task {
            if let result = await manager.claim(setupToken: token) {
                claimed = ClaimedConnection(connectionId: result.connectionId, accounts: result.accounts)
            }
            isClaiming = false
        }
    }

    private func finish() {
        guard let claimed else { return }
        for account in claimed.accounts {
            guard let target = selections[account.id] else { continue }
            manager.addLink(connectionId: claimed.connectionId, account: account, targetAccountGuid: target)
        }
        dismiss()
    }

    private func cancel() {
        if let claimed {
            manager.discardConnectionIfUnused(claimed.connectionId)
        }
        dismiss()
    }
}

#Preview {
    LinkBankAccountView(session: BookSession(), manager: BankLinkManager())
}
