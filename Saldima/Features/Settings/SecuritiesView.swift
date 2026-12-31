// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// All shares and funds of the book.
struct SecuritiesView: View {
    let app: AppModel
    let model: SecuritiesModel
    @State private var draft: SecuritiesModel.Draft?

    var body: some View {
        List {
            if let securities = model.securities {
                ForEach(securities) { security in
                    Button { open(model.draft(of: security)) } label: {
                        SaldimaRow(title: security.card.name.isEmpty ? security.card.code : security.card.name, subtitle: model.about(security)) { EmptyView() } trailing: { EmptyView() }
                    }
                    .foregroundStyle(Color.primary)
                }
                if securities.isEmpty {
                    ContentUnavailableView("No shares yet", systemImage: "chart.line.uptrend.xyaxis", description: Text("Shares and funds show here once an account is kept in them."))
                }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Shares and funds")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Add", systemImage: "plus") { open(model.new()) }.disabled(model.securities == nil) }
        }
        .task { await model.load() }
        .sheet(item: $draft) { SecurityFormView(app: app, model: model, draft: $0) }
    }

    private func open(_ new: SecuritiesModel.Draft) {
        model.problem = nil
        draft = new
    }
}

private struct SecurityFormView: View {
    let app: AppModel
    let model: SecuritiesModel
    @State var draft: SecuritiesModel.Draft
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Company or fund", text: $draft.security.card.name)
                    TextField("Symbol, such as ACME", text: $draft.security.card.code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Market, if it matters", text: $draft.security.card.market).autocorrectionDisabled()
                    TextField("Shown on a computer as", text: $draft.security.symbol).autocorrectionDisabled()
                    TextField("ISIN or another number", text: $draft.security.isin).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Picker("Smallest part", selection: $draft.security.parts) {
                        ForEach(SecuritiesModel.parts(with: draft.security.parts), id: \.self) { parts in
                            Text(verbatim: parts == 1 ? "1" : "1/" + parts.formatted(.number)).tag(parts)
                        }
                    }
                } footer: {
                    if draft.old != nil { Text("A change shows everywhere in your book.") }
                }
                if draft.canBeRemoved {
                    Section {
                        Button("Delete", role: .destructive) { asksToDelete = true }
                            .confirmationDialog("Delete these shares?", isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { Task { if await model.remove(draft) { dismiss() } } }
                            } message: {
                                Text("Their prices are deleted too. This cannot be undone.")
                            }
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(draft.old == nil ? say("New shares") : say("Edit shares"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.save(draft) { dismiss() } } }.disabled(!draft.isComplete || model.isWorking)
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
    }
}
