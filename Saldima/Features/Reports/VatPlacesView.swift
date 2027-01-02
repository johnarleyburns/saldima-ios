// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaBook
import SaldimaCore
import SaldimaPresentation

/// Each account with its field of the German advance return.
struct VatPlacesView: View {
    @State var model: VatPlacesModel
    @State private var words = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if model.canSuggest {
                Section { Button("Suggest lines for all accounts", systemImage: "wand.and.stars") { model.suggest() } }
            }
            ForEach(model.groups) { group in
                let some = group.accounts.filter { words.isEmpty || $0.path.localizedStandardContains(words) }
                if !some.isEmpty {
                    Section(group.title) {
                        ForEach(some) { account in
                            Picker(account.name, selection: Binding(get: { model.number(of: account) }, set: { model.choose($0, for: account) })) {
                                Text("None").tag("")
                                ForEach(model.fields(for: account)) { Text(verbatim: VatPlacesModel.title(of: $0)).tag($0.number) }
                            }
                            .pickerStyle(.navigationLink)
                        }
                    }
                }
            }
            if model.accounts.isEmpty {
                if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.load() } } else { ProgressView().frame(maxWidth: .infinity) }
            }
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
        }
        .navigationTitle("Accounts on the return")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $words)
        .disabled(model.isWorking)
        .announces(model.problem)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { if await model.save() { dismiss() } } }.disabled(!model.hasChanges)
            }
        }
        .task { if model.accounts.isEmpty { await model.load() } }
    }
}
