// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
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
                if model.canChangeSides {
                    Picker("Kind", selection: $model.kind) {
                        ForEach(EntryModel.Kind.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                basics
                if model.canChangeSides {
                    sides
                } else {
                    Section {} footer: { Text("The accounts and amounts of this one can only be changed in desktop GnuCash for now.") }
                }
                details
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
            if model.canChangeSides {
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

    @ViewBuilder private var sides: some View {
        Section {
            if !model.isSplit {
                row(model.kind == .transfer ? .money : .other)
                row(model.kind == .transfer ? .other : .money)
            } else {
                ForEach(model.lines, id: \.self) { line($0) }
                    .onDelete { places in places.map { model.lines[$0] }.forEach(model.removeLine) }
            }
            Button(model.isSplit ? "Add a line" : "Split\u{2026}") { model.addLine() }
        } footer: {
            if let text = model.difference ?? model.warning { Text(text) }
        }
        if model.isSplit {
            Section {
                row(.money)
            } footer: {
                if model.difference != nil, let warning = model.warning { Text(warning) }
            }
        }
    }

    private func line(_ id: Guid) -> some View {
        HStack {
            Button { picking = .line(id) } label: {
                Text(model.accountName(on: .line(id)) ?? "Choose").frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            TextField(model.rest, text: $model[amount: id])
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120)
                .accessibilityLabel("Amount for \(model.accountName(on: .line(id)) ?? "this line")")
        }
    }

    /// Everything GnuCash has room for, out of the way until it is wanted.
    private var details: some View {
        Section {
            DisclosureGroup("More") {
                TextField("Number", text: $model.number)
                TextField("Notes", text: $model.notes, axis: .vertical)
                if model.canChangeSides {
                    memo(.money)
                    ForEach(model.lines, id: \.self) { memo(.line($0)) }
                }
            }
        }
    }

    private func memo(_ side: EntryModel.Side) -> some View {
        TextField("Memo for \(model.accountName(on: side) ?? model.title(of: side))", text: $model[memo: side])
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
