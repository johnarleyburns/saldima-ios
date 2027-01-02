// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

import SaldimaBook
import SaldimaCore
import SaldimaPresentation

/// One of the app's own lists, or the accounts of a file.
struct StartingAccountsPicker: View {
    @Binding var template: BookTemplate
    @State private var taken: BookTemplate?
    @State private var takesFile = false
    @State private var problem: String?

    var body: some View {
        Picker("Starting accounts", selection: $template) {
            if let taken { Text(taken.title).tag(taken) }
            ForEach(BookTemplates.all) { Text($0.title).tag($0) }
        }
        .pickerStyle(.navigationLink)
        Button("From a GnuCash file\u{2026}", systemImage: "folder") { takesFile = true }
            .fileImporter(isPresented: $takesFile, allowedContentTypes: [.data]) { result in
                guard case .success(let url) = result else { return }
                let isOpen = url.startAccessingSecurityScopedResource()
                defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                take(try? Data(contentsOf: url), url.lastPathComponent)
            }
            .announces(problem)
        if let problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
    }

    private func take(_ file: Data?, _ name: String) {
        problem = nil
        do {
            let new = try BookTemplate(file: file ?? Data(), named: name)
            (taken, template) = (new, new)
        } catch {
            problem = (error as? ImportFormatError)?.message ?? say("This file could not be read.")
        }
    }
}

/// Adds accounts for another part of life to a book that is in use.
struct StartingAccountsView: View {
    let app: AppModel
    @Bindable var model: StartingAccountsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    StartingAccountsPicker(template: $model.template)
                } footer: {
                    Text(model.template.about)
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
