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
