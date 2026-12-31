// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// The accounts that Saldima asks a bank about.
struct LinkedBanksView: View {
    let app: AppModel
    let bank: BankModel
    let talk: BankTalkModel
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
                            .accessibilityLabel(say("Remove \(link.account)"))
                    }
                }
                Button("Link a bank", systemImage: "plus") { connecting = bank.connecting() }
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
            say("Stop getting transactions for \(removing?.account ?? "")?"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { link in
            Button("Remove", role: .destructive) { Task { await bank.remove(link.id) } }
        } message: { link in
            Text(link.waiting > 0
                ? say("\(count: link.waiting) waiting in Review will be thrown away. What is in your book stays.")
                : say("What is in your book stays."))
        }
        .sheet(item: $connecting) { ConnectBankView(app: app, model: $0, talk: talk) }
    }
}
