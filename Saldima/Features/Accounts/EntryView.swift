// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Enter an expense, an income or a transfer, or change one.
struct EntryView: View {
    let app: AppModel
    @Bindable var model: EntryModel
    @State private var picking: EntryModel.Side?
    @State private var asksToLeave = false
    @FocusState private var typesAmount: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                if model.isSimple {
                    Picker("Kind", selection: $model.kind) {
                        ForEach(EntryModel.Kind.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                basics
                if model.isSimple { sides } else { parts }
            }
            .disabled(model.isSaving)
            .navigationTitle(model.isNew ? "New entry" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if model.hasChanges { asksToLeave = true } else { dismiss() } }
                        .disabled(model.isSaving)
                        .confirmationDialog("Discard what you entered?", isPresented: $asksToLeave) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await model.save() } }.disabled(!model.canSave)
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.hasChanges || model.isSaving)
        .announces(model.problem)
        .announces(model.warning)
        .coveredWhenAway(app)
        .task {
            if model.isNew { typesAmount = true }
            await model.prepare()
        }
        .onChange(of: model.isSaved) { _, isSaved in
            if isSaved { dismiss() }
        }
        .sheet(item: $picking) { side in
            CategoryPicker(app: app, title: LocalizedStringKey(model.title(of: side))) {
                model.choices(for: side, search: $0)
            } choose: {
                model.choose($0, for: side)
            }
        }
    }

    private var basics: some View {
        Section {
            if model.isSimple {
                LabeledContent("Amount") {
                    TextField("0.00", text: $model.amount)
                        .keyboardType(.decimalPad)
                        .focused($typesAmount)
                        .accessibilityLabel("Amount")
                        .multilineTextAlignment(.trailing)
                }
            }
            LabeledContent("Description") {
                TextField("Shop, person or reason", text: $model.what, axis: .vertical)
                    .accessibilityLabel("Description")
                    .multilineTextAlignment(.trailing)
            }
            DatePicker("Date", selection: $model.pickedDate, displayedComponents: .date)
        }
    }

    private var sides: some View {
        Section {
            row(model.kind == .transfer ? .money : .other)
            row(model.kind == .transfer ? .other : .money)
        } footer: {
            if let warning = model.warning { Text(warning) }
        }
    }

    private var parts: some View {
        Section {
            ForEach(model.parts) { part in
                Button { picking = .part(part.id) } label: {
                    LabeledContent {
                        Text(part.amount).font(.saldimaAmount)
                    } label: {
                        Text(part.account).foregroundStyle(model.canMoveParts ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    }
                }
                .disabled(!model.canMoveParts)
            }
        } footer: {
            Text([
                model.canMoveParts
                    ? "Tap an account to choose another. The amounts of a split can only be changed in desktop GnuCash for now."
                    : "The accounts and amounts of this one can only be changed in desktop GnuCash for now.",
                model.warning,
            ].compactMap(\.self).joined(separator: " "))
        }
    }

    private func row(_ side: EntryModel.Side) -> some View {
        Button { picking = side } label: {
            LabeledContent {
                let name = model.accountName(on: side)
                Text(name ?? "Choose").foregroundStyle(name == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            } label: {
                Text(model.title(of: side)).foregroundStyle(Color.primary)
            }
        }
    }
}
