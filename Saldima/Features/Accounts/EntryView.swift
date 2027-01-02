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
    @State private var loan: LoanModel?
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
                    if !model.others.isEmpty { otherCurrencies }
                    if !model.shareSides.isEmpty { shares }
                    if model.isTurnedEachTime { Section {} footer: { Text("Each time, the other currency is worked out at the nearest price in your book.") } }
                } else {
                    Section {} footer: { Text("Its accounts and amounts cannot be changed here. If something is wrong, delete it and enter it again.") }
                }
                if let repeats = model.repeats { RepeatSections(model: repeats, first: model.date) }
                if model.repeats != nil, model.canChangeSides { formulas }
                details
            }
            .disabled(model.isSaving)
            .navigationTitle(!model.isNew ? say("Edit") : model.repeats == nil ? say("New entry") : say("New scheduled entry"))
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
        .task(id: model.rateKey) { await model.loadRates() }
        .onChange(of: model.isSaved) { _, isSaved in
            if isSaved { dismiss() }
        }
        .sheet(isPresented: Binding(get: { loan != nil }, set: { if !$0 { loan = nil } })) {
            if let loan { LoanView(app: app, currency: model.currency, loan: loan) { model.take($0) } }
        }
        .sheet(item: $picking) { side in
            CategoryPicker(app: app, title: String(model.title(of: side))) {
                model.choices(for: side, search: $0)
            } choose: {
                model.choose($0, for: side)
            }
        }
    }

    private var basics: some View {
        Section {
            if model.canChangeSides {
                LabeledContent(model.amountTitle) {
                    TextField(AmountText.zero(in: model.currency), text: $model.amount)
                        .keyboardType(model.usesFormulas ? .asciiCapable : .decimalPad)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($typesAmount)
                        .multilineTextAlignment(.trailing)
                }
            }
            LabeledContent("Description") {
                TextField("Shop, person or reason", text: $model.what, axis: .vertical)
                    .multilineTextAlignment(.trailing)
            }
            DatePicker(model.repeats == nil ? say("Date") : say("Starts"), selection: $model.pickedDate, displayedComponents: .date)
        }
    }

    private var formulas: some View {
        Section {
            Toggle("Amounts are formulas", isOn: $model.usesFormulas)
            if let new = model.newLoan { Button("Pay back a loan\u{2026}") { loan = new } }
        } footer: {
            if model.usesFormulas {
                Text("Such as hours * 25.50. You are asked for each word every time, and i is how often it has happened.")
            }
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
            Button(model.isSplit ? say("Add a line") : say("Split\u{2026}")) { model.addLine() }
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

    /// How many shares the money stands for.
    private var shares: some View {
        Section {
            ForEach(model.shareSides) { side in
                LabeledContent(side.name) {
                    TextField("0", text: $model[count: side.id])
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel(say("Number of shares in \(side.name)"))
                }
            }
        } header: {
            Text("Number of shares")
        }
    }

    /// How much it is in the currencies of the other accounts.
    private var otherCurrencies: some View {
        Section {
            ForEach(model.others, id: \.self) { code in
                LabeledContent(say("Amount in \(code)")) {
                    TextField(model.suggestion(for: code), text: $model[total: code])
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
        } footer: {
            let rates = model.others.compactMap(model.rateText)
            if !rates.isEmpty { Text(rates.joined(separator: " ")) }
        }
    }

    private func line(_ id: Guid) -> some View {
        HStack {
            Button { picking = .line(id) } label: {
                Text(model.accountName(on: .line(id)) ?? (model.paysBack(id) ? say("Choose the loan") : say("Choose"))).frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            TextField(model.rest, text: $model[amount: id])
                .keyboardType(model.usesFormulas ? .asciiCapable : .numbersAndPunctuation)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: model.usesFormulas ? 200 : 120)
                .accessibilityLabel(say("Amount for \(model.accountName(on: .line(id)) ?? say("this line"))"))
        }
    }

    /// Everything GnuCash has room for, out of the way until it is wanted.
    private var details: some View {
        Section {
            DisclosureGroup("More") {
                if let repeats = model.repeats {
                    TextField("Name of the schedule", text: Binding(get: { repeats.name }, set: { repeats.name = $0 }))
                }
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
        TextField(say("Memo for \(model.accountName(on: side) ?? model.title(of: side))"), text: $model[memo: side])
    }

    private func row(_ side: EntryModel.Side) -> some View {
        Button { picking = side } label: {
            LabeledContent {
                let name = model.accountName(on: side)
                Text(name ?? say("Choose")).foregroundStyle(name == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            } label: {
                Text(model.title(of: side)).foregroundStyle(Color.primary)
            }
        }
    }
}

/// Three numbers from the contract, which become the formulas of a payment.
private struct LoanView: View {
    let app: AppModel
    let currency: String
    @State var loan: LoanModel
    let onDone: (LoanModel) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field(say("Still owed"), AmountText.zero(in: currency), $loan.owed, .decimalPad)
                    field(say("Interest a year, in percent"), "0", $loan.percent, .decimalPad)
                    field(say("Payments left"), "0", $loan.payments, .numberPad)
                } footer: {
                    if let payment = loan.payment(currency: currency) { Text(say("Each payment is \(payment).")) }
                }
                if loan.payment(currency: currency) != nil {
                    Section { NavigationLink("Every payment") { LoanPlanView(payments: loan.plan(currency: currency)) } }
                }
            }
            .navigationTitle("Loan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(loan)
                        dismiss()
                    }
                    .disabled(loan.payment(currency: currency) == nil)
                }
            }
        }
        .coveredWhenAway(app)
    }

    private func field(_ title: String, _ empty: String, _ text: Binding<String>, _ keyboard: UIKeyboardType) -> some View {
        // The name in full, and the field takes what is left.
        HStack {
            Text(title).layoutPriority(1).accessibilityHidden(true)
            TextField(empty, text: text).keyboardType(keyboard).multilineTextAlignment(.trailing).accessibilityLabel(Text(title))
        }
    }
}

/// What each payment of a loan pays back, and what is interest.
private struct LoanPlanView: View {
    let payments: [LoanModel.Payment]

    var body: some View {
        List(payments) { payment in
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                LabeledContent(say("Payment \(count: payment.id)")) { Text(payment.left).font(.saldimaRowAmount) }
                Text(say("\(payment.back) paid back, \(payment.interest) interest")).font(.saldimaCaption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .navigationTitle("Every payment")
        .navigationSubtitle("What is still owed after each one")
        .navigationBarTitleDisplayMode(.inline)
    }
}
