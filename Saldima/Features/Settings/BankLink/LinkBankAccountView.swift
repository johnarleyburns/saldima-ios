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
        // Real, numbered steps for the actual SimpleFIN Bridge flow --
        // confirmed against bridge.simplefin.org and its own developer
        // guide, not invented: "Get started"/"Sign in" both lead to
        // bridge.simplefin.org's own login, where connecting a bank is the
        // whole point of the service; a Setup Token is generated there and
        // only works once, which is why it's step 3, not something this
        // app can fetch for you. Steps 4-5 are this screen's own two
        // sections below (`tokenSection`, then `pickerSections`), named
        // explicitly so this reads as one continuous flow rather than
        // stopping short at "go paste a token somewhere."
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                instructionRow(1, "Go to bridge.simplefin.org and sign in, or create an account if you don't have one.")
                instructionRow(2, "Connect your bank (or banks) there.")
                instructionRow(3, "Create a setup token and copy it. It only works once, so copy it right away.")
                instructionRow(4, "Come back here and paste it below.")
                instructionRow(5, "Choose which Saldima account to link each SimpleFIN account to.")
            }
            .padding(.vertical, Spacing.xs)
        } header: {
            Text("Connect through SimpleFIN")
        }
        Section {
            TextField("Setup token", text: $setupToken, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("linkBankAccount.setupToken")
        } footer: {
            Text("Paste the one-time setup token from step 3 above. It only works once.")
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

    /// One numbered step in the "Connect through SimpleFIN" instructions
    /// above -- a plain `Text` pairing, not a `Label`/SF Symbol badge: the
    /// number itself is the marker, matching how a step-by-step recipe or
    /// manual numbers things, and keeping this screen's one real visual
    /// anchor (the accent-colored step number) distinct from this app's
    /// icon-driven list rows elsewhere (`AccountLabel`, `SaldimaRow`).
    private func instructionRow(_ step: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text("\(step).")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(minWidth: 20, alignment: .leading)
            Text(text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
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
