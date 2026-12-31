// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Any four numbers of a loan give the fifth.
struct LoanCalculatorView: View {
    @State private var loan: LoanCalculator

    init(currency: String) { _loan = State(initialValue: LoanCalculator(currency: currency)) }

    var body: some View {
        Form {
            Section {
                Picker("Work out", selection: $loan.wanted) {
                    ForEach(LoanCalculator.Field.allCases) { Text($0.title).tag($0) }
                }
                ForEach(LoanCalculator.Field.allCases.filter { $0 != loan.wanted }) { field in
                    LabeledContent(field.title) {
                        TextField("0", text: $loan[field]).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                            .accessibilityLabel(field.title)
                    }
                }
            }
            Section {
                LabeledContent(loan.wanted.title) { Text(loan.answer ?? "\u{2013}").font(.saldimaAmountLarge) }
                if let paid = loan.paid { LabeledContent("Paid in all") { Text(paid).font(.saldimaAmount) } }
            } footer: {
                if loan.isImpossible { Text("No loan has these numbers. The payment may be too small for the interest.") }
            }
            Section {
                Picker("Paid", selection: $loan.paymentsAYear) {
                    ForEach(LoanCalculator.frequencies, id: \.self) { Text(LoanCalculator.title(ofFrequency: $0)).tag($0) }
                }
                Picker("Interest is added", selection: $loan.compounding) {
                    ForEach(LoanCalculator.frequencies, id: \.self) { Text(LoanCalculator.title(ofFrequency: $0)).tag(Int?.some($0)) }
                    Text(LoanCalculator.title(ofFrequency: nil)).tag(Int?.none)
                }
                Toggle("Paid at the start of each period", isOn: $loan.isPaidAtStart)
            } footer: {
                Text("Nothing of this goes into your book. To pay back a loan, add a scheduled entry.")
            }
        }
        .navigationTitle(Feature.loan.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
