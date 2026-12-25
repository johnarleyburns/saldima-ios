// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Gets a one-time link and opens it, which downloads the book.
struct ExportButton: View {
    let account: AccountModel
    let title: LocalizedStringKey
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            Task { if let link = await account.exportLink() { openURL(link) } }
        } label: {
            HStack {
                Text(title)
                if account.isExporting {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(account.isExporting)
        .announces(account.exportProblem)
        if let problem = account.exportProblem {
            Text(problem).font(.callout).foregroundStyle(Color.saldimaProblem)
        }
    }
}

/// Mockup `delete`.
struct DeleteAccountView: View {
    let app: AppModel
    let account: AccountModel
    @State private var typed = ""
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Text("Your account locks now. After 7 days, everything is permanently deleted, including backups. Until then, a link in your email can undo it.")
            }
            if account.isBilledByApple {
                Section {
                    Label("Apple still bills you until you cancel.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.saldimaWarning)
                    Link("Cancel with Apple first", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
                }
            }
            Section {
                ExportButton(account: account, title: "Download my book first")
            } footer: {
                Text("This downloads the book that is open now. Switch books to download another.")
            }
            Section("Type DELETE to confirm") {
                TextField("DELETE", text: $typed)
                    .accessibilityLabel("Type DELETE to confirm")
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }
            Section {
                Button("Delete my account", role: .destructive) {
                    Task { problem = await app.deleteAccount() }
                }
                .disabled(typed != "DELETE" || app.isDeleting)
                if app.isDeleting { ProgressView() }
                if let problem { Text(problem).font(.callout).foregroundStyle(Color.saldimaProblem) }
            }
        }
        .navigationTitle("Delete account")
        .announces(problem)
        .navigationBarBackButtonHidden(app.isDeleting)
    }
}
