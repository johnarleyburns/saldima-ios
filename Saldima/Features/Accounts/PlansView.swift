// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Everything that happens again and again.
struct PlansView: View {
    let app: AppModel
    let session: Session
    @State private var entry: EntryModel?
    @State private var leaving: Plan?

    private var model: PlansModel { session.plans }

    var body: some View {
        List {
            if let entered = model.entered {
                Label(entered, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary)
            }
            PlansDue(model: model)
            if !model.soon.isEmpty {
                Section("Soon") { ForEach(model.soon) { row($0) } }
            }
            if !model.all.isEmpty {
                Section("All") {
                    ForEach(model.all) { one in
                        Button { entry = session.plan(changing: one.plan) } label: { row(one) }
                            .buttonStyle(.plain)
                            .swipeActions { delete(one) }
                            .contextMenu { delete(one) }
                    }
                }
            }
        }
        .overlay {
            if model.isKnown, !model.isUsed {
                ContentUnavailableView {
                    Label("Nothing scheduled", systemImage: "repeat")
                } description: {
                    Text("Rent, salary, a loan: enter it once, and it is ready each time it is due.")
                } actions: {
                    Button("Add") { entry = session.newPlan() }.mainButton()
                }
            } else if !model.isKnown {
                if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.load() } } else { ProgressView() }
            }
        }
        .navigationTitle("Scheduled")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New scheduled entry", systemImage: "plus") { entry = session.newPlan() }
            }
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .sheet(item: $entry) { EntryView(app: app, model: $0) }
        .confirmationDialog(
            "Delete this schedule?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible,
            presenting: leaving
        ) { plan in
            Button("Delete", role: .destructive) { Task { await model.delete(plan) } }
        } message: { _ in
            Text("What it has entered so far stays in your book.")
        }
    }

    private func row(_ row: PlansModel.Row) -> some View {
        SaldimaRow(title: row.title, subtitle: row.subtitle) {
            EmptyView()
        } trailing: {
            Text(row.amount).font(.saldimaAmount)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(row.day == nil ? .isButton : [])
    }

    private func delete(_ row: PlansModel.Row) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { leaving = row.plan }
    }
}

/// What is due, to enter or to skip. In the list of plans, and among what waits for review.
struct PlansDue: View {
    let model: PlansModel

    var body: some View {
        if !model.due.isEmpty {
            Section {
                ForEach(model.due) { card($0) }
                if model.ready > 1 {
                    Button(say("Enter all \(count: model.ready)")) { Task { await model.enterAll() } }
                }
            } header: {
                Text("Due")
            } footer: {
                if let problem = model.problem { Text(problem).foregroundStyle(Color.saldimaProblem) }
            }
            .disabled(model.isWorking)
            .announces(model.problem)
        } else if let problem = model.problem {
            Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
        }
    }

    private func card(_ row: PlansModel.Row) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            SaldimaRow(title: row.title, subtitle: row.subtitle) {
                EmptyView()
            } trailing: {
                Text(row.amount).font(.saldimaAmount)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.spoken)
            if !row.plan.canEnter {
                Text("This one has another currency, or a formula that the app cannot read. Enter it in desktop GnuCash.").font(.callout).foregroundStyle(.secondary)
            }
            // Each has the name that it has in the formula.
            ForEach(row.plan.canEnter ? row.plan.asks : [], id: \.self) { letter in
                LabeledContent {
                    TextField("0", text: Binding(get: { model[letter, of: row] }, set: { model[letter, of: row] = $0 }))
                        .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().multilineTextAlignment(.trailing).accessibilityLabel(Text(verbatim: letter))
                } label: {
                    Text(verbatim: letter).accessibilityHidden(true)
                }
            }
            HStack {
                Button("Skip") { Task { await model.skip(row) } }.tint(.secondary)
                    .accessibilityLabel(say("Skip \(row.title)"))
                Spacer()
                if row.plan.canEnter {
                    Button("Enter", systemImage: "checkmark") { Task { await model.enter(row) } }
                        .accessibilityLabel(say("Enter \(row.title)"))
                        .mainButton()
                        .disabled(!model.canEnter(row))
                }
            }
        }
        .padding(.vertical, Spacing.xs)
        // Or the whole card is one button.
        .buttonStyle(.bordered)
    }
}
