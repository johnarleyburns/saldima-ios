// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Shares bought or sold, a dividend, or a split.
struct TradeView: View {
    let app: AppModel
    @Bindable var model: TradeModel
    @State private var picking: TradeModel.Side?
    @State private var asksToLeave = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Picker("Kind", selection: $model.kind) {
                    ForEach(TradeModel.Kind.allCases, id: \.self) { Text(TradeModel.title(of: $0)) }
                }
                basics
                if model.kind != .split { accounts }
                Section {
                    DisclosureGroup("More") { TextField(model.usualWords, text: $model.what, axis: .vertical).accessibilityLabel("Description") }
                }
            }
            .disabled(model.isSaving)
            .navigationTitle(model.account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if model.hasChanges { asksToLeave = true } else { dismiss() } }
                        .confirmationDialog("Discard what you entered?", isPresented: $asksToLeave) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await model.save() } }.disabled(!model.canSave)
                }
            }
        }
        .interactiveDismissDisabled(model.hasChanges || model.isSaving)
        .announces(model.problem)
        .coveredWhenAway(app)
        .task(id: model.question) { await model.ask() }
        .onChange(of: model.isSaved) { _, isSaved in if isSaved { dismiss() } }
        .sheet(item: $picking) { side in
            CategoryPicker(app: app, title: model.title(of: side)) { model.choices(for: side, search: $0) } choose: { model.choose($0, for: side) }
        }
    }

    private var basics: some View {
        Section {
            if model.trades || model.kind == .split { field(model.countTitle, "0", $model.count) }
            if model.kind != .split { field(say("Amount in \(model.currency)"), AmountText.zero(in: model.currency), $model.amount) }
            DatePicker("Date", selection: $model.pickedDate, displayedComponents: .date)
        } footer: {
            VStack(alignment: .leading) {
                if model.isShort {
                    Text(say("There are \(model.held) now: that many are owed."))
                } else if model.kind == .sell, model.hasNone {
                    Text("There are none, so this sells what is borrowed. The profit counts when it is bought back.")
                } else if model.kind != .buy {
                    Text(say("There are \(model.held) now."))
                }
                if model.kind == .capital { Text("It makes what the shares have cost smaller, and is no income.") }
                if model.kind == .distribution { Text("A fund counts it as paid out and keeps it. It is income, and the shares have cost so much more.") }
                if let price = model.priceText { Text(price) }
            }
        }
    }

    private var accounts: some View {
        Section {
            if model.kind != .distribution { row(.money) }
            if model.trades {
                field(say("Fee"), AmountText.zero(in: model.currency), $model.fee)
                if !model.fee.isEmpty { feeRow }
            }
            if model.ends { field(say("Profit"), model.profitSuggestion, $model.profit, .numbersAndPunctuation) }
            if model.ends || model.kind == .dividend || model.kind == .distribution { row(.income) }
        } footer: {
            if model.ends { Text("The profit is worked out as if the oldest shares are sold first. Type another one if your broker says so. A loss is negative.") }
        }
    }

    /// A category of its own, or back to the cost.
    @ViewBuilder private var feeRow: some View {
        row(.fee)
        if model.feeAccount != nil { Button(model.kind == .buy ? say("Make it part of the cost") : say("Take it from the profit")) { model.choose(nil, for: .fee) } }
    }

    private func field(_ title: String, _ empty: String, _ text: Binding<String>, _ keyboard: UIKeyboardType = .decimalPad) -> some View {
        LabeledContent(title) { TextField(empty, text: text).keyboardType(keyboard).multilineTextAlignment(.trailing) }
    }

    private func row(_ side: TradeModel.Side) -> some View {
        Button { picking = side } label: {
            LabeledContent {
                Text(model.name(on: side)).foregroundStyle(.secondary)
            } label: {
                Text(model.title(of: side)).foregroundStyle(Color.primary)
            }
        }
    }
}
