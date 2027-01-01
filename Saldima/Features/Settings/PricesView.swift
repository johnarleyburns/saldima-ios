// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// What other currencies and shares were worth, day by day.
struct PricesView: View {
    let app: AppModel
    let model: PricesModel
    let quotes: QuotesModel
    @State private var draft: PricesModel.Draft?

    var body: some View {
        List {
            if model.isKnown {
                Section {
                    if quotes.isConnected { CheckPricesButton(model: quotes) }
                    NavigationLink { OnlinePricesView(model: quotes) } label: {
                        LabeledContent("Online prices", value: quotes.isConnected ? say("On") : say("Off"))
                    }
                } footer: {
                    if let text = quotes.problem ?? quotes.news { Text(text) }
                }
                ForEach(model.sections) { section in
                    Section(section.title) {
                        ForEach(section.prices) { price in
                            Button { open(model.draft(of: price)) } label: {
                                LabeledContent {
                                    Text(model.text(price)).font(.saldimaRowAmount)
                                } label: {
                                    Text(model.day(of: price)).foregroundStyle(Color.primary)
                                }
                            }
                        }
                    }
                }
                if model.sections.isEmpty {
                    Section {
                        ContentUnavailableView("No prices yet", systemImage: "chart.line.uptrend.xyaxis", description: Text("With a price, other currencies and shares count in your reports."))
                    }
                }
                if !model.sections.isEmpty { Section { NavigationLink("Remove old prices") { OldPricesView(model: model, old: model.newOld()) } } }
                Section {
                    Toggle("Trading accounts", isOn: Binding(get: { model.hasTrading }, set: { isOn in Task { await model.setTrading(isOn) } })).disabled(model.isWorking)
                } footer: {
                    Text(model.problem ?? say("For GnuCash: an entry between two currencies or with shares also gets a counterpart for each of them. You do not see these here. Your reports stay the same."))
                }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Prices")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add", systemImage: "plus") { if let new = model.newPrice() { open(new) } }.disabled(model.newPrice() == nil)
            }
        }
        .task {
            await model.load()
            await quotes.load()
        }
        .announces(quotes.problem ?? quotes.news)
        .sheet(item: $draft) { PriceFormView(app: app, model: model, draft: $0) }
    }

    private func open(_ new: PricesModel.Draft) {
        model.problem = nil
        draft = new
    }
}

private struct PriceFormView: View {
    let app: AppModel
    let model: PricesModel
    @State var draft: PricesModel.Draft
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    Picker("Currency or share", selection: $draft.unit) {
                        ForEach(model.units) { Text(model.name(of: $0)).tag($0) }
                    }
                    TextField("Price", text: $draft.value).keyboardType(.decimalPad)
                    Picker("In this currency", selection: $draft.currency) {
                        ForEach(model.currencies) { Text(model.name(of: $0)).tag($0) }
                    }
                    DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                }
                if !draft.isNew {
                    Section {
                        Button("Delete", role: .destructive) { asksToDelete = true }
                            .confirmationDialog("Delete this price?", isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { Task { if await model.delete(draft.id) { dismiss() } } }
                            }
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(draft.isNew ? say("New price") : say("Price"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.save(draft) { dismiss() } } }.disabled(draft.value.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
    }
}

/// Many at once, up to a day.
private struct OldPricesView: View {
    let model: PricesModel
    @State var old: PricesModel.Old
    @State private var count: Int?
    @State private var asks = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
            Section {
                DatePicker("Up to this day", selection: $old.to, displayedComponents: .date)
                Picker("Prices of", selection: $old.unit) {
                    Text("All").tag(UnitCard?.none)
                    ForEach(model.units) { Text(model.name(of: $0)).tag(UnitCard?.some($0)) }
                }
                Picker("Keep", selection: $old.keep) { ForEach(DeleteOldPrices.Keep.allCases) { Text(name(of: $0)).tag($0) } }
                Toggle("Also prices entered by hand", isOn: $old.alsoTyped)
            }
            Section {
                Button(say("Remove these prices (\(count: count ?? 0))"), role: .destructive) { asks = true }
                    .disabled((count ?? 0) == 0 || model.isWorking)
                    .confirmationDialog("Remove these prices? This cannot be undone.", isPresented: $asks, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) { Task { if await model.delete(old) { dismiss() } } }
                    }
            }
        }
        .navigationTitle("Remove old prices")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
        .task(id: old) { count = await model.count(old) }
    }

    private func name(of keep: DeleteOldPrices.Keep) -> String {
        switch keep {
        case .none: say("None")
        case .lastOfWeek: say("The last one of each week")
        case .lastOfMonth: say("The last one of each month")
        case .lastOfQuarter: say("The last one of each quarter")
        case .lastOfYear: say("The last one of each year")
        }
    }
}
