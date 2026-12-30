// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Moves the income and the expenses of a year into equity.
struct YearClosingView: View {
    let app: AppModel
    let session: Session
    @State private var model: YearClosingModel
    @State private var picking: YearClosingModel.Side?
    @State private var form: AccountFormModel?
    @State private var asksToClose = false
    @State private var reopening: YearClosingModel.Past?

    init(app: AppModel, session: Session) {
        (self.app, self.session) = (app, session)
        _model = State(initialValue: session.yearClosing())
    }

    var body: some View {
        Form {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
            }
            Section {
                DatePicker("Last day of the year", selection: $model.pickedDate, displayedComponents: .date)
                row(.income)
                row(.expenses)
                Button("New account") { form = session.newAccount(in: model.equity) }
                LabeledContent("Description") { TextField("Description", text: $model.words).multilineTextAlignment(.trailing) }
            } footer: {
                Text("Income and expenses start at zero again, and equity gets the profit. You do not have to do this: the reports show every year by itself without it.")
            }
            if model.isKnown {
                Section {
                    ForEach(model.lines) { line in
                        LabeledContent(line.title) { Text(line.amount).font(.saldimaRowAmount) }
                    }
                    if model.lines.isEmpty { Text("There is nothing to close on that day.").foregroundStyle(.secondary) }
                    Button("Close the year") { asksToClose = true }
                        .disabled(!model.canClose)
                        .confirmationDialog("Close the year?", isPresented: $asksToClose, titleVisibility: .visible) {
                            Button("Close the year") { Task { await model.close() } }
                        } message: {
                            Text("It adds entries on that day. Nothing is deleted or locked, and you can take it back.")
                        }
                }
                if !model.past.isEmpty {
                    Section("Closed before") {
                        ForEach(model.past) { past in
                            LabeledContent {
                                Button("Take back") { reopening = past }.buttonStyle(.borderless)
                            } label: {
                                Text(past.day)
                                if !past.words.isEmpty { Text(past.words) }
                            }
                        }
                    }
                }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .disabled(model.isWorking)
        .navigationTitle("Close a year")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
        .task(id: model.day) { await model.load() }
        .confirmationDialog(
            "Delete the closing entries?", isPresented: Binding { reopening != nil } set: { if !$0 { reopening = nil } }, titleVisibility: .visible, presenting: reopening
        ) { past in
            Button("Delete", role: .destructive) { Task { await model.reopen(past.id) } }
        } message: { Text($0.day) }
        .sheet(item: $picking) { side in
            CategoryPicker(app: app, title: model.title(of: side)) { model.choices(search: $0) } choose: { model.choose($0, for: side) }
        }
        .sheet(item: $form) { form in
            AccountFormView(app: app, model: form) { made in
                if let made { model.choose(made, for: model.income == nil ? .income : .expenses) }
            }
        }
    }

    private func row(_ side: YearClosingModel.Side) -> some View {
        Button { picking = side } label: {
            LabeledContent {
                Text(model.name(on: side)).foregroundStyle(.secondary)
            } label: {
                Text(model.title(of: side)).foregroundStyle(Color.primary)
            }
        }
    }
}
