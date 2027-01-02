// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Writes a transfer that a German bank carries out.
struct TransferView: View {
    let app: AppModel
    let session: Session
    @State private var model: TransferModel
    @State private var isPicking = false
    @State private var connecting: ConnectBankModel?

    init(app: AppModel, session: Session) {
        (self.app, self.session) = (app, session)
        _model = State(initialValue: session.transfer())
    }

    var body: some View {
        Form {
            if model.isKnown {
                if model.sources.isEmpty { nothing } else { form }
                sent
            }
        }
        .overlay {
            if !model.isKnown {
                if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.load() } } else { ProgressView() }
            }
        }
        .navigationTitle(Feature.transfer.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .sheet(isPresented: $isPicking) {
            CategoryPicker(app: app, title: say("Choose category")) { model.choices(search: $0) } choose: { model.choose($0) }
        }
        .sheet(item: $connecting, onDismiss: { Task { await model.load() } }) { ConnectBankView(app: app, model: $0, talk: session.talk) }
        .sheet(isPresented: Binding { model.step != .writing } set: { if !$0 { close() } }) { TransferCheckView(app: app, model: model, talk: session.talk, close: close) }
    }

    private func close() {
        if model.step == .looking { model.goBack() } else { model.startAgain() }
    }

    private var nothing: some View {
        Section {
            Text("Link your bank in Germany first.")
            Button("Link a bank", systemImage: "plus") { connecting = session.bank.connecting() }
        }
    }

    @ViewBuilder private var form: some View {
        if model.sources.count > 1 {
            Section {
                Picker("From", selection: $model.source) { ForEach(model.sources) { Text($0.accountName).tag(Guid?.some($0.id)) } }
            }
        }
        Section {
            TextField("Payee", text: $model.payee).textContentType(.name)
            TextField("IBAN", text: $model.iban).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.saldimaAmount)
            if let problem = model.ibanProblem { Text(problem).font(.saldimaNote).foregroundStyle(Color.saldimaProblem) }
        } header: {
            Text("To")
        }
        Section {
            LabeledContent(say("Amount") + " (EUR)") {
                TextField(AmountText.zero, text: $model.amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.saldimaAmount)
            }
            TextField("What it is for", text: $model.text)
        }
        if model.canFile {
            Section {
                Button { isPicking = true } label: {
                    LabeledContent {
                        Text(model.categoryName ?? say("Later")).foregroundStyle(.secondary)
                    } label: {
                        Text("Category").foregroundStyle(Color.primary)
                    }
                }
            } footer: {
                Text("With a category, it goes into your book at once.")
            }
        }
        Section { Button("Continue") { model.look() }.disabled(!model.canLook) }
    }

    @ViewBuilder private var sent: some View {
        if !model.past.isEmpty {
            Section {
                ForEach(model.past) { one in
                    Button { model.use(one.id) } label: {
                        SaldimaRow(title: one.payee, subtitle: one.isCertain ? one.detail : say("Not certain") + " \u{B7} " + one.detail) {
                            EmptyView()
                        } trailing: {
                            Text(one.amount).font(.saldimaAmount)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("Remove", role: .destructive) { Task { await model.forget(one.id) } } }
                }
            } header: {
                Text("Sent before")
            } footer: {
                Text("Tap one to fill in the same again.")
            }
        }
    }
}

/// All of it once more, then the bank's questions, and how it ended.
private struct TransferCheckView: View {
    let app: AppModel
    let model: TransferModel
    let talk: BankTalkModel
    let close: () -> Void
    @State private var time = BackgroundTime()

    var body: some View {
        NavigationStack {
            Form {
                switch model.step {
                case .writing: EmptyView()
                case .looking: looking
                case .sent:
                    Section { Label("Your bank has the transfer", systemImage: "checkmark.circle.fill") }
                    summary
                case .uncertain:
                    Section {
                        Label(TransferModel.unsure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.saldimaProblem)
                    }
                    summary
                }
            }
            .navigationTitle(model.step == .looking ? say("Check the transfer") : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: model.step == .looking ? .cancellationAction : .confirmationAction) {
                    Button(model.step == .looking ? say("Cancel") : say("Done")) {
                        // While the bank waits, this only takes the question back.
                        if model.isWorking { talk.giveUp() } else { close() }
                    }
                    .disabled(model.isWorking && talk.question == nil)
                }
            }
        }
        .interactiveDismissDisabled(model.isWorking)
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear { talk.isInline = true }
        .onDisappear { talk.isInline = false }
    }

    @ViewBuilder private var looking: some View {
        if talk.question != nil { BankQuestionSections(talk: talk) }
        summary
        if let warning = model.warning, !model.isWorking {
            Section { Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Color.saldimaProblem) }
        }
        if let problem = model.problem {
            Section { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
        }
        if !model.isWorking {
            Section {
                Button(say("Send \(model.amountText)")) {
                    Task {
                        // Long enough to go over to the bank's app and back.
                        time.start()
                        await model.send()
                        time.end()
                    }
                }
            } footer: {
                Text("Your bank compares the name with the account and asks you to confirm. Until then, nothing is paid.")
            }
        } else if talk.question == nil {
            LabeledContent("Asking your bank") { ProgressView() }
        }
    }

    private var summary: some View {
        Section {
            LabeledContent("Amount") { Text(model.amountText).font(.saldimaAmountLarge) }
            LabeledContent("Payee") { Text(model.payee) }
            LabeledContent("IBAN") { Text(model.ibanText).font(.saldimaAmount).textSelection(.enabled) }
            if !model.text.isEmpty { LabeledContent("What it is for") { Text(model.text) } }
            if let from = model.from { LabeledContent("From") { Text(from.accountName) } }
            if model.canFile { LabeledContent("Category") { Text(model.categoryName ?? say("Later")) } }
        }
    }
}
