// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// The lots of an account: which entries belong together.
struct LotsView: View {
    let app: AppModel
    @State var model: LotsModel
    @State private var draft: LotsModel.Draft?
    @State private var path: [Guid] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let problem = model.problem, draft == nil { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                if model.isKnown {
                    if !model.open.isEmpty { Section { lots(model.open) } }
                    if !model.closed.isEmpty { Section("Nothing left") { lots(model.closed) } }
                    if !model.loose.isEmpty {
                        Section("In no lot") { ForEach(model.loose) { side in LotSide(model: model, side: side, lot: nil) } }
                    }
                    if model.open.isEmpty, model.closed.isEmpty, model.loose.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
                } else if let trouble = model.trouble {
                    TroubleView(trouble: trouble) { await model.load() }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .disabled(model.isWorking)
            .navigationTitle("Lots")
            .navigationSubtitle(model.account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("New lot", systemImage: "plus") { open(model.newDraft()) }.disabled(!model.isKnown) }
            }
            .navigationDestination(for: Guid.self) { LotView(model: model, id: $0) { open($0) } }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .task { await model.load() }
        .sheet(item: $draft) { LotForm(app: app, model: model, draft: $0) }
    }

    private func lots(_ lots: [GetLots.Lot]) -> some View {
        ForEach(lots) { lot in
            NavigationLink(value: lot.id) {
                SaldimaRow(title: model.title(of: lot), subtitle: lot.notes.isEmpty ? nil : lot.notes) { EmptyView() } trailing: { Text(model.text(lot.balance)).font(.saldimaRowAmount) }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func open(_ new: LotsModel.Draft) {
        model.problem = nil
        draft = new
    }
}

private struct LotView: View {
    let model: LotsModel
    let id: Guid
    let edit: (LotsModel.Draft) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let lot = model.lot(id) {
                if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                Section {
                    LabeledContent("What is left") { Text(model.text(lot.balance)).font(.saldimaRowAmount) }
                    if !lot.notes.isEmpty { Text(lot.notes) }
                } footer: {
                    if lot.isOfBusiness { Text("This belongs to an invoice, a bill or a payment, so it changes only with them.") }
                }
                if !lot.sides.isEmpty { Section { ForEach(lot.sides) { LotSide(model: model, side: $0, lot: lot) } } }
                Section {
                    Button("Name and notes") { edit(model.draft(of: lot)) }
                    if !lot.isOfBusiness, lot.sides.isEmpty {
                        Button("Delete", role: .destructive) { Task { if await model.delete(lot.id) { dismiss() } } }
                    }
                }
            }
        }
        .disabled(model.isWorking)
        .navigationTitle(model.lot(id).map(model.title) ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// An entry, with the lots that it can go to.
private struct LotSide: View {
    let model: LotsModel
    let side: GetLots.Side
    let lot: GetLots.Lot?

    var body: some View {
        if lot?.isOfBusiness == true {
            row
        } else {
            Menu {
                ForEach(model.targets.filter { $0.id != lot?.id }) { target in
                    Button(say("Move to \(model.title(of: target))")) { Task { _ = await model.put(side.id, into: target.id) } }
                }
                if lot != nil { Button("Take out of this lot") { Task { _ = await model.put(side.id, into: nil) } } }
            } label: {
                row
            }
            .buttonStyle(.plain)
            .disabled(lot == nil && model.targets.isEmpty)
        }
    }

    private var row: some View {
        SaldimaRow(title: side.text, subtitle: model.day(of: side)) { EmptyView() } trailing: { Text(model.text(side.amount)).font(.saldimaRowAmount) }
            .accessibilityElement(children: .combine)
    }
}

private struct LotForm: View {
    let app: AppModel
    let model: LotsModel
    @State var draft: LotsModel.Draft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                TextField("Name", text: $draft.title)
                TextField("Notes", text: $draft.notes, axis: .vertical)
            }
            .disabled(model.isWorking)
            .navigationTitle(draft.lot == nil ? say("New lot") : say("Lot"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.save(draft) { dismiss() } } }.disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty || model.isWorking)
                }
            }
        }
        .coveredWhenAway(app)
    }
}
