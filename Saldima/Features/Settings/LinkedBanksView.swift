// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// The accounts that Saldima asks a bank about.
struct LinkedBanksView: View {
    let app: AppModel
    let bank: BankModel
    @State private var connecting: ConnectBankModel?
    @State private var removing: BankModel.LinkedBank?

    var body: some View {
        List {
            if let links = bank.links {
                if let problem = bank.removeProblem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                ForEach(links) { link in
                    SaldimaRow(title: link.account, subtitle: link.detail) {
                        EmptyView()
                    } trailing: {
                        Button("Remove", role: .destructive) { removing = link }.buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(link.account)")
                    }
                }
                Button("Connect a bank", systemImage: "plus") { connecting = bank.connecting() }
            }
        }
        .overlay {
            if bank.links == nil {
                if let trouble = bank.linksTrouble {
                    TroubleView(trouble: trouble) { await bank.loadLinks() }
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Linked banks")
        .announces(bank.removeProblem)
        .task { await bank.loadLinks() }
        .refreshable { await bank.loadLinks() }
        .confirmationDialog(
            "Stop getting transactions for \(removing?.account ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { link in
            Button("Remove", role: .destructive) { Task { await bank.remove(link.id) } }
        } message: { link in
            Text(link.waiting > 0
                ? "\(link.waiting) waiting in Review will be thrown away. What is in your book stays."
                : "What is in your book stays.")
        }
        .sheet(item: $connecting) { ConnectBankView(app: app, model: $0) }
    }
}

/// Mockup `connect-bank`.
private struct ConnectBankView: View {
    let app: AppModel
    let model: ConnectBankModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                switch model.step {
                case .token: token
                case .choosing: choosing
                case .done:
                    Label("Connected", systemImage: "checkmark.circle.fill")
                    Text("New bank transactions will wait for you in Review.").foregroundStyle(.secondary)
                }
                if let problem = model.problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                        if model.canTryAgain {
                            Button("Try again") { Task { await model.tryAgain() } }
                        }
                    }
                }
                if model.isWorking {
                    LabeledContent("Asking your bank") { ProgressView() }
                }
            }
            .navigationTitle("Connect a bank")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: model.step == .done ? .confirmationAction : .cancellationAction) {
                    Button(model.step == .done ? "Done" : "Cancel") { dismiss() }.disabled(model.isWorking)
                }
                if model.step == .choosing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Link") { Task { await model.link() } }.disabled(!model.canLink)
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.isWorking)
        .announces(model.problem)
        .coveredWhenAway(app)
    }

    @ViewBuilder private var token: some View {
        Section {
            Text("Saldima reads transactions through SimpleFIN Bridge, a separate paid service. It cannot move money.")
                .foregroundStyle(.secondary)
        }
        Section("1. Get a setup token") {
            Text("Sign in to SimpleFIN, connect your bank, and copy the token.")
            Link("Open SimpleFIN", destination: URL(string: "https://bridge.simplefin.org")!)
        }
        Section {
            // The clipboard is read when this is tapped, and at no other time.
            PasteButton(payloadType: String.self) { texts in
                guard let text = texts.first else { return }
                Task { await model.paste(text) }
            }
            .disabled(model.isWorking)
        } header: {
            Text("2. Paste it here")
        } footer: {
            Text("It works once. This iPhone keeps the connection in its Keychain and asks SimpleFIN itself. A new iPhone needs a new token.")
        }
    }

    private var choosing: some View {
        Section {
            ForEach(model.rows) { row in
                if row.isLinked {
                    LabeledContent(row.name) { Text("Linked") }
                } else {
                    Picker(row.name, selection: Binding(
                        get: { model.choice(for: row.id) }, set: { model.choose($0, for: row.id) }
                    )) {
                        Text("Do not link").tag(Guid?.none)
                        ForEach(model.options(for: row.id)) { Text($0.name).tag(Guid?.some($0.id)) }
                    }
                    .pickerStyle(.navigationLink)
                    if let problem = row.problem {
                        Text(problem).font(.callout).foregroundStyle(Color.saldimaProblem)
                    }
                }
            }
        } header: {
            Text("3. Choose the accounts")
        } footer: {
            Text("Match each bank account to the one in your book that it belongs to.")
        }
    }
}
