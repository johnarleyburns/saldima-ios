// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Tick what is on the statement until the difference is zero.
struct ReconcileView: View {
    let app: AppModel
    let session: Session
    @Bindable var model: ReconcileModel
    @State private var entry: EntryModel?
    @State private var payment: EntryModel?
    @State private var asksToPay = false
    @State private var path: [Route] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    DatePicker("Statement date", selection: $model.pickedDate, displayedComponents: .date)
                    LabeledContent(model.endingTitle) {
                        TextField(AmountText.zero(in: model.currency), text: $model.ending)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                    }
                    if let starting = model.starting { LabeledContent("Starting balance", value: starting) }
                    if model.hasInside { Toggle("With the accounts inside", isOn: $model.isInside) }
                } footer: {
                    if let last = model.lastReconciled { Text(last) }
                }
                if let problem = model.problem {
                    Section { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                }
                if model.isKnown {
                    entries
                } else if let trouble = model.trouble {
                    TroubleView(trouble: trouble) { await model.load() }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .disabled(model.isWorking)
            .navigationTitle("Reconcile")
            .navigationSubtitle(model.account.name)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaBar(edge: .bottom) { if model.isKnown { bottom } }
            .opensRoutes(app: app, session: session)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu("Close") {
                        Button("Keep the ticks for later") { Task { await model.keepForLater() } }
                        Button("Close without saving", role: .destructive) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isWorking {
                        ProgressView()
                    } else {
                        Button("Finish") { Task { await model.finish() } }.disabled(!model.canFinish)
                    }
                }
            }
        }
        .interactiveDismissDisabled()
        .announces(model.problem)
        .coveredWhenAway(app)
        .task(id: model.question) { await model.load() }
        // An entry was changed or deleted from here.
        .onChange(of: session.overview.changes) { if !model.isDone { Task { await model.load() } } }
        .sheet(item: $entry, onDismiss: { Task { await model.endEntering() } }) { EntryView(app: app, model: $0) }
        .onChange(of: model.isDone) { _, isDone in if isDone { if model.dueText == nil { dismiss() } else { asksToPay = true } } }
        .alert("Pay the card?", isPresented: $asksToPay) {
            Button("Enter the payment") { payment = session.entry(paying: model) }
            Button("Not now", role: .cancel) { dismiss() }
        } message: {
            Text(say("\(model.dueText ?? "") is owed on \(model.account.name)."))
        }
        .sheet(item: $payment, onDismiss: { dismiss() }) { EntryView(app: app, model: $0) }
    }

    private func show(_ id: Guid) {
        if let header = model.header(of: id) { path.append(.transaction(header)) }
    }

    private var entries: some View {
        Section {
            ForEach(model.rows) { row in
                Button { model.tick(row.id) } label: {
                    SaldimaRow(title: row.title, titleFont: .saldimaRowTitle, subtitle: row.day) {
                        Image(systemName: row.isTicked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(row.isTicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    } trailing: {
                        Text(row.amount).font(.saldimaRowAmount).fixedSize()
                    }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.spoken)
                .accessibilityAddTraits(row.isTicked ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(named: say("Show the entry")) { show(row.id) }
                .contextMenu { Button("Show the entry", systemImage: "doc.text.magnifyingglass") { show(row.id) } }
                .swipeActions { Button("Show the entry", systemImage: "doc.text.magnifyingglass") { show(row.id) }.tint(.saldimaAccent) }
            }
            if model.missing != nil {
                Button("Enter what is missing", systemImage: "plus") {
                    model.startEntering()
                    entry = session.entry(missingIn: model)
                }
            }
            if model.canSearch { Button("Find what adds up", systemImage: "wand.and.stars") { Task { await model.searchTicks() } } }
            if model.rows.isEmpty { Text("Nothing is left to reconcile up to this day.").foregroundStyle(.secondary) }
        } header: {
            HStack {
                Text("On the statement")
                Spacer()
                if !model.rows.isEmpty {
                    Button(model.areAllTicked ? say("Untick all") : say("Tick all")) { model.tickAll(!model.areAllTicked) }.font(.saldimaNote)
                }
            }
        }
    }

    private var bottom: some View {
        Group {
            if let difference = model.difference {
                let state = Label(
                    model.isBalanced ? say("It adds up") : say("Difference"),
                    systemImage: model.isBalanced ? "checkmark.circle.fill" : "circle.dashed")
                let amount = Text(difference).font(.saldimaAmountLarge)
                // Very large text needs two lines.
                ViewThatFits(in: .horizontal) {
                    HStack { state.fixedSize(); Spacer(); amount.fixedSize() }
                    VStack(alignment: .leading, spacing: Spacing.xs) { state; amount }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("Enter the balance from the statement.").frame(maxWidth: .infinity)
            }
        }
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: DesignTokens.barRadius, style: .continuous))
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
    }
}
