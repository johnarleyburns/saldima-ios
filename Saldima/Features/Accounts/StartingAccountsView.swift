// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaBook
import SaldimaCore
import SaldimaPresentation

/// Adds accounts for another part of life to a book that is in use.
struct StartingAccountsView: View {
    let app: AppModel
    @Bindable var model: StartingAccountsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Starting accounts", selection: $model.template) {
                        ForEach(BookTemplates.all) { Text(say(Phrase(stringLiteral: $0.name))).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text(say(Phrase(stringLiteral: model.template.description)))
                }
                if let problem = model.problem {
                    Section { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                }
                if model.isKnown { accounts }
            }
            .disabled(model.isWorking)
            .navigationTitle("Add accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add") { Task { await model.save() } }.disabled(!model.canSave) }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .task(id: model.template) { await model.load() }
        .onChange(of: model.isDone) { _, isDone in if isDone { dismiss() } }
    }

    private var accounts: some View {
        Section {
            ForEach(model.rows) { row in
                Button { model.turn(row.id) } label: {
                    SaldimaRow(title: row.name, subtitle: row.place.isEmpty ? nil : row.place) {
                        Image(systemName: row.isChosen ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(row.isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(row.isChosen ? [.isButton, .isSelected] : .isButton)
            }
            if model.rows.isEmpty { Text("Your book has all of these already.").foregroundStyle(.secondary) }
        } footer: {
            if !model.rows.isEmpty { Text("What your book has already is left out and stays as it is.") }
        }
    }
}
