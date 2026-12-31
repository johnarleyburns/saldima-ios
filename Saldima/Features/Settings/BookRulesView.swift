// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Settings that are kept in the book, so that desktop GnuCash goes by them too.
struct BookRulesView: View {
    @State var model: BookRulesModel

    var body: some View {
        Form {
            if model.isKnown {
                if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                Section {
                    Toggle("Lock old entries", isOn: Binding(get: { model.isLocking }, set: { isOn in set(isOn ? BookRulesModel.usualDays : 0) }))
                    if model.isLocking {
                        LabeledContent("Older than this many days") {
                            TextField("Days", value: Binding(get: { model.lockDays }, set: { set(max(1, $0)) }), format: .number.grouping(.never))
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing).fixedSize()
                        }
                    }
                } footer: {
                    Text("They can still be read and reconciled, but not changed, deleted or added to.")
                }
                Section {
                    Toggle("A number for each side", isOn: Binding(get: { model.numbersSides }, set: { isOn in Task { await model.setNumbersSides(isOn) } }))
                } footer: {
                    Text("The number that you enter, such as that of a check, then belongs to the side in the bank account and not to the whole entry. GnuCash calls this \"Use Split Action Field for Number\".")
                }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Book options")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
        .task { await model.load() }
    }

    private func set(_ days: Int) { Task { await model.setLockDays(days) } }
}
