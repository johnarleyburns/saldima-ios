// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Buildings, machines and furniture, and what of them is an expense in a year.
struct DepreciationView: View {
    let app: AppModel
    let session: Session
    @State private var model: DepreciationModel
    @State private var draft: DepreciationModel.Draft?

    init(app: AppModel, session: Session) {
        (self.app, self.session) = (app, session)
        _model = State(initialValue: session.depreciation())
    }

    var body: some View {
        List {
            if let problem = model.problem, draft == nil {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
            }
            if model.isKnown {
                if model.cards.isEmpty {
                    ContentUnavailableView(
                        "Nothing to depreciate yet", systemImage: Feature.depreciation.symbol,
                        description: Text("Add a building, furniture or a machine that you use for years. Its cost becomes an expense little by little."))
                } else {
                    Section {
                        Picker("Year", selection: $model.year) {
                            ForEach(model.years, id: \.self) { Text(verbatim: String($0)).tag($0) }
                        }
                        ForEach(model.cards) { card in
                            Button { open(model.draft(of: card.asset)) } label: {
                                SaldimaRow(title: card.asset.name, subtitle: model.detail(card)) { EmptyView() } trailing: {
                                    Text(model.text(card.now)).font(.saldimaRowAmount)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                        }
                        LabeledContent("Total") { Text(model.total).font(.saldimaRowAmount) }
                    } footer: {
                        if model.isMidQuarter { Text("Much of it came in the last three months of the year, so the mid-quarter tables of the IRS count.") }
                    }
                    ForEach(model.sold, id: \.name) { sale in
                        Section {
                            ForEach(sale.lines) { line in
                                LabeledContent {
                                    Text(line.amount).font(.saldimaRowAmount)
                                } label: {
                                    Text(verbatim: line.line.isEmpty ? line.name : "\(line.line)  \(line.name)")
                                }
                            }
                        } header: {
                            Text(verbatim: "Form 4797: \(sale.name)")
                        }
                    }
                    Section {
                        Button("Enter in the book") { Task { await model.enter() } }.disabled(!model.canEnter)
                        if let entered = model.entered { LabeledContent("In it so far") { Text(entered).font(.saldimaRowAmount) } }
                    }
                }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .disabled(model.isWorking)
        .navigationTitle(Feature.depreciation.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.cards.isEmpty {
                ToolbarItem(placement: .secondaryAction) {
                    ShareLink(item: CsvFile(text: model.csv, name: Feature.depreciation.title), preview: SharePreview(Feature.depreciation.title, image: Image(systemName: "tablecells"))) {
                        Label("Spreadsheet (CSV)", systemImage: "tablecells")
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Add", systemImage: "plus") { open(model.newDraft()) }.disabled(!model.isKnown)
            }
        }
        .announces(model.problem)
        .task(id: model.year) { await model.load() }
        .sheet(item: $draft) { DepreciationForm(app: app, session: session, model: model, draft: $0) }
    }

    private func open(_ new: DepreciationModel.Draft) {
        model.problem = nil
        draft = new
    }
}

private struct DepreciationForm: View {
    let app: AppModel
    let session: Session
    let model: DepreciationModel
    @State var draft: DepreciationModel.Draft
    @State private var picking: DepreciationModel.Side?
    @State private var making: AccountFormModel?
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Name", text: $draft.name)
                    Picker("Kind", selection: $draft.kind) {
                        ForEach([DepreciationKind.home, .building, .vehicle, .five, .seven, .fifteen, .straight]) { Text(DepreciationModel.name(of: $0)).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    if draft.kind == .straight { Stepper(value: $draft.years, in: 1...100) { LabeledContent("Long, in years") { Text(draft.years, format: .number) } } }
                    LabeledContent {
                        TextField("0", text: $draft.cost).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    } label: {
                        Text(draft.kind.isBuilding ? say("Cost without the land") : say("Cost")).layoutPriority(1)
                    }
                    DatePicker("In use since", selection: $draft.since, displayedComponents: .date)
                }
                if draft.kind == .vehicle {
                    Section {
                        Stepper(value: $draft.use, in: 5...100, step: 5) { LabeledContent("Used for the business") { Text(Double(draft.use) / 100, format: .percent) } }
                        Toggle("More than 6,000 pounds", isOn: $draft.isHeavy)
                    } footer: {
                        Text(model.advice(draft).joined(separator: " "))
                    }
                }
                if draft.kind.isAmerican, !draft.kind.isBuilding, !(draft.kind == .vehicle && draft.use <= 50) {
                    Section {
                        LabeledContent { TextField("0", text: $draft.atOnce).keyboardType(.decimalPad).multilineTextAlignment(.trailing) } label: { Text(verbatim: "Section 179") }
                        Picker("Special allowance", selection: $draft.allowance) {
                            ForEach(Array(Set([0, 20, 40, 50, 60, 80, 100, draft.allowance])).sorted(), id: \.self) { Text(Double($0) / 100, format: .percent).tag($0) }
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            Text("Section 179 comes off the cost first, then the special allowance. The rest goes by the tables of the IRS.")
                            Text("Section 179 cannot be more than what your business earned.")
                        }
                    }
                }
                Section {
                    row(.expense, draft.expense)
                    row(.writtenOff, draft.writtenOff)
                    Button("New account") { making = session.newAccount(in: model.parent(for: draft.expense == nil ? .expense : .writtenOff)) }
                }
                Section {
                    Toggle("Sold or given up", isOn: $draft.isGone)
                    if draft.isGone {
                        DatePicker("Last day", selection: $draft.until, displayedComponents: .date)
                        LabeledContent {
                            TextField("0", text: $draft.soldFor).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        } label: {
                            Text(draft.kind.isBuilding ? say("Sold for, without the land") : say("Sold for")).layoutPriority(1)
                        }
                        LabeledContent("What the sale cost") { TextField("0", text: $draft.saleCosts).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    }
                } footer: {
                    if draft.isGone, draft.kind.isAmerican { Text("With the price, the list shows the lines of Form 4797 for that year. Land is sold on a line of its own, and is not in them.") }
                }
                if !draft.isNew {
                    Section {
                        Button("Delete", role: .destructive) { asksToDelete = true }
                            .confirmationDialog(say("Delete \(draft.name)?"), isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { Task { if await model.delete(draft.id) { dismiss() } } }
                            } message: {
                                Text("What is in your book stays.")
                            }
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(draft.isNew ? say("New") : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.save(draft) { dismiss() } } }.disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || model.isWorking)
                }
            }
            .sheet(item: $picking) { side in
                CategoryPicker(app: app, title: model.title(of: side)) { model.choices(side, search: $0) } choose: { choose($0, for: side) }
            }
            .sheet(item: $making) { form in
                AccountFormView(app: app, model: form) { made in
                    if let made { choose(made, for: draft.expense == nil ? .expense : .writtenOff) }
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
    }

    private func choose(_ account: Guid, for side: DepreciationModel.Side) {
        if side == .expense { draft.expense = account } else { draft.writtenOff = account }
    }

    private func row(_ side: DepreciationModel.Side, _ account: Guid?) -> some View {
        Button { picking = side } label: {
            LabeledContent {
                Text(model.name(of: account)).foregroundStyle(.secondary)
            } label: {
                Text(model.title(of: side)).foregroundStyle(Color.primary)
            }
        }
    }
}
