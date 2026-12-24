// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

struct SettingsView: View {
    let app: AppModel
    let session: Session
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ThemeKeys.appearance) private var appearance = AppearanceChoice.system
    @AppStorage(SettingsKeys.lockDelay) private var lockDelay = LockDelay.standard
    @State private var asksToSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Lock", selection: $lockDelay) {
                        ForEach(LockDelay.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceChoice.allCases) { Text($0.name).tag($0) }
                    }
                }
                Section("Bank") {
                    NavigationLink { LinkedBanksView(app: app, bank: session.bank) } label: {
                        LabeledContent("Linked banks", value: "\(session.overview.overview?.bank.links ?? 0)")
                    }
                }
                Section {
                    Link("Use with ChatGPT or Claude", destination: URL(string: "https://saldima.com/mcp")!)
                } header: {
                    Text("Assistants")
                } footer: {
                    Text("Shows how to connect Saldima, so that they can answer questions about your book.")
                }
                Section("Account") {
                    if let payment = session.account.payment {
                        LabeledContent {
                            Text(payment.title)
                        } label: {
                            Text("Subscription")
                            if let detail = payment.detail { Text(detail) }
                        }
                    }
                    ExportButton(account: session.account, title: "Download my book")
                    NavigationLink("Delete account") { DeleteAccountView(app: app, account: session.account) }
                }
                Section {
                    Button("Sign out", role: .destructive) { asksToSignOut = true }
                        .confirmationDialog("Sign out of Saldima on this iPhone?", isPresented: $asksToSignOut) {
                            Button("Sign out", role: .destructive) { Task { await app.signOut() } }
                        } message: {
                            Text("Your book stays on saldima.com.")
                        }
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Version \(version)")
                        Link("Source code", destination: app.sourceURL)
                        Link("Privacy", destination: URL(string: "https://saldima.com/privacy")!)
                    }
                    .padding(.top, Spacing.m)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(AccentChoice.green.color)
        .coveredWhenAway(app)
        .task { await session.account.load() }
        .onChange(of: lockDelay) { _, delay in app.lock.delay = delay }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(number) (\(build))"
    }
}

private extension LockDelay {
    var name: LocalizedStringKey {
        switch self {
        case .immediately: "Immediately"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        case .fifteenMinutes: "After 15 minutes"
        }
    }
}
