// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// What new invoices and bills start with. GnuCash has it under the properties of the book, too.
struct BusinessRulesView: View {
    let model: BusinessModel
    @State var rules: BusinessRulesCard
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
            if !model.taxRates.isEmpty {
                Section {
                    tax(say("Sales tax for customers"), $rules.customerTaxId)
                    tax(say("Sales tax for vendors"), $rules.vendorTaxId)
                } footer: {
                    Text("For new invoices and bills of those who have none of their own.")
                }
            }
            Section {
                Picker("Dates on invoices", selection: $rules.dates) {
                    ForEach([CheckChoices.DateStyle.local, .american, .british, .european, .iso], id: \.self) { Text(model.sample(rules, $0)).tag($0) }
                    Text("Another one").tag(CheckChoices.DateStyle.pattern)
                }
                if rules.dates == .pattern {
                    TextField("%d %B %Y", text: $rules.pattern).autocorrectionDisabled().textInputAutocapitalization(.never)
                    LabeledContent("Example", value: model.sample(rules, .pattern))
                }
            } footer: {
                if rules.dates == .pattern { Text("%d is the day, %m the month, %B its name and %Y the year.") }
            }
            Section("Numbers") {
                ForEach($rules.counters) { $counter in
                    NavigationLink { CounterView(model: model, name: name(of: counter.id), counter: $counter) } label: {
                        LabeledContent(name(of: counter.id), value: model.sample(counter))
                    }
                }
            }
        }
        .disabled(model.isWorking)
        .navigationTitle("Numbers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { if await model.saveRules(rules) { dismiss() } } }.disabled(rules == model.rules || model.isWorking)
            }
        }
        .announces(model.problem)
    }

    private func tax(_ title: String, _ id: Binding<Guid?>) -> some View {
        Picker(title, selection: id) {
            Text("None").tag(Guid?.none)
            ForEach(model.taxRates) { Text(model.name(of: $0)).tag(Guid?.some($0.id)) }
        }
    }

    private func name(of count: BusinessRulesCard.Count) -> String {
        switch count {
        case .invoice: say("Invoices")
        case .bill: say("Bills")
        case .voucher: say("Expense vouchers")
        case .customer: say("Customers")
        case .vendor: say("Vendors")
        case .employee: say("Employees")
        case .job: say("Jobs")
        }
    }
}

private struct CounterView: View {
    let model: BusinessModel
    let name: String
    @Binding var counter: BusinessRulesCard.Counter

    var body: some View {
        Form {
            Section {
                LabeledContent("Next number") {
                    TextField("1", value: $counter.next, format: .number.grouping(.never)).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                LabeledContent("In front of it") { TextField("None", text: $counter.before).multilineTextAlignment(.trailing).autocorrectionDisabled() }
                Stepper(value: $counter.digits, in: 1...12) { LabeledContent("Digits", value: counter.digits.formatted()) }
                LabeledContent("Behind it") { TextField("None", text: $counter.after).multilineTextAlignment(.trailing).autocorrectionDisabled() }
            } footer: {
                Text("A number that is in use already is never given twice.")
            }
            Section { LabeledContent("Example", value: model.sample(counter)) }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
