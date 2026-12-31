// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Adds an account, or changes one.
struct AccountFormView: View {
    let app: AppModel
    @Bindable var model: AccountFormModel
    var onDone: (Guid?) -> Void = { _ in }
    @State private var picksPlace = false
    @State private var picksHeir = false
    @State private var asksToDelete = false
    @State private var asksToLeave = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment

    var body: some View {
        NavigationStack {
            Group {
                if model.isKnown {
                    form
                } else if let trouble = model.trouble {
                    TroubleView(trouble: trouble) { await model.load() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(model.isNew ? say("New account") : say("Edit account"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if model.hasChanges { asksToLeave = true } else { dismiss() } }
                        .disabled(model.isWorking)
                        .confirmationDialog("Discard what you entered?", isPresented: $asksToLeave) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await model.save() } }.disabled(!model.canSave)
                }
            }
        }
        .interactiveDismissDisabled(model.hasChanges || model.isWorking)
        .announces(model.problem)
        .coveredWhenAway(app)
        .task { await model.load() }
        .onChange(of: model.isDone) { _, isDone in
            guard isDone else { return }
            onDone(model.made)
            dismiss()
        }
        .sheet(isPresented: $picksPlace) {
            CategoryPicker(app: app, title: say("Inside")) { model.places($0) } choose: { model.card.parentId = $0 }
        }
        .sheet(isPresented: $picksHeir) {
            CategoryPicker(app: app, title: say("Move its transactions to")) { model.heirs($0) } choose: { other in Task { await model.remove(movingTo: other) } }
        }
    }

    private var hasColor: Binding<Bool> {
        Binding { model.card.color != nil } set: { model.card.color = $0 ? .usual : nil }
    }

    private var form: some View {
        Form {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
            }
            Section {
                TextField("Name", text: $model.card.name)
                Picker("Kind", selection: $model.kind) {
                    ForEach(model.kinds, id: \.self) { Text(AccountFormModel.title(of: $0)).tag($0) }
                }
                .disabled(model.kinds.count < 2)
                Button { picksPlace = true } label: {
                    LabeledContent {
                        Text(model.parentName).foregroundStyle(.secondary)
                    } label: {
                        Text("Inside").foregroundStyle(Color.primary)
                    }
                }
                if model.isShares {
                    TextField("Symbol, such as ACME", text: $model.security.code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .disabled(!model.canChangeSecurity)
                    if model.isNew {
                        TextField("Company or fund", text: $model.security.name)
                        TextField("Market, if it matters", text: $model.security.market)
                    }
                } else {
                    Picker("Currency", selection: $model.card.unit) {
                        ForEach(model.units, id: \.self) { Text(model.name(ofUnit: $0)).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    .disabled(!model.canChangeUnit)
                }
            }
            if model.takesOpening {
                Section {
                    LabeledContent(model.openingTitle) {
                        TextField(AmountText.zero(in: model.card.unit), text: $model.opening).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    if !model.opening.isEmpty { DatePicker("Date", selection: $model.openedOn, displayedComponents: .date) }
                }
            }
            Section {
                DisclosureGroup("More") {
                    TextField("Number", text: $model.card.code)
                    TextField("Description", text: $model.card.about, axis: .vertical)
                    TextField("Notes", text: $model.card.notes, axis: .vertical)
                    Toggle("Only groups other accounts", isOn: $model.card.isGroup)
                    Toggle("Hidden", isOn: $model.card.isHidden)
                    Toggle("Color", isOn: hasColor)
                    if let color = Binding($model.card.color) {
                        ColorPicker("Choose a color", selection: color.shown(in: environment), supportsOpacity: false)
                    }
                }
            }
            Section {
                LabeledContent("Highest balance") { TextField("None", text: $model.highest).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing) }
                LabeledContent("Lowest balance") { TextField("None", text: $model.lowest).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing) }
                if model.hasInside { Toggle("Count the accounts inside too", isOn: $model.limitsInside) }
            } footer: {
                Text("The list of accounts tells you when there is more or less in it.")
            }
            if model.hasInside {
                Section {
                    NavigationLink("Number accounts") { if let inside = model.inside() { NumberAccountsView(model: inside) } }
                    NavigationLink("Same settings") { if let inside = model.inside() { PassOnView(model: inside) } }
                } header: {
                    Text("Accounts inside")
                } footer: {
                    if model.hasChanges { Text("Save your changes first.") }
                }
                .disabled(model.hasChanges)
            }
            if !model.isNew {
                Section {
                    Button("Delete account", role: .destructive) { asksToDelete = true }
                        .confirmationDialog("Delete this account?", isPresented: $asksToDelete, titleVisibility: .visible) {
                            if model.needsPlaceForContents {
                                Button("Move its transactions\u{2026}") { picksHeir = true }
                            } else {
                                Button("Delete", role: .destructive) { Task { await model.remove() } }
                            }
                        } message: {
                            Text(model.needsPlaceForContents ? say("Its transactions have to go to another account first.") + " " + model.removalText : model.removalText)
                        }
                }
            }
        }
        .disabled(model.isWorking)
    }
}
