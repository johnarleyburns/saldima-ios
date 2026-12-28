// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Who files the American tax return, and where each account goes on it.
struct TaxReturnView: View {
    let app: AppModel
    @State private var model: TaxReturnModel

    init(app: AppModel, model: TaxReturnModel) {
        self.app = app
        _model = State(initialValue: model)
    }

    var body: some View {
        List {
            if model.isKnown {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Name on the return", text: $model.filer).onSubmit { Task { await model.saveFiler() } }
                    Picker("Who files", selection: Binding(get: { model.kind }, set: { kind in Task { await model.saveFiler(kind: kind) } })) {
                        ForEach(TaxFilerKind.allCases) { Text(TaxReturnModel.name(of: $0)).tag($0) }
                    }
                } footer: {
                    if model.kind.isBusiness { Text("The lines of this form can only be chosen in GnuCash on a computer. The report shows what was chosen there.") }
                }
                if model.kind != .nobody {
                    accounts(say("Income"), model.accounts(ofIncome: true))
                    accounts(say("Expenses"), model.accounts(ofIncome: false))
                }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .disabled(model.isWorking)
        .navigationTitle("Accounts on the return")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
        .task { await model.load() }
        .onDisappear { Task { await model.saveFiler() } }
    }

    @ViewBuilder private func accounts(_ title: String, _ accounts: [GetTaxReturn.Account]) -> some View {
        if !accounts.isEmpty {
            Section(title) {
                ForEach(accounts) { account in
                    if model.kind.isBusiness {
                        label(account)
                    } else {
                        NavigationLink { TaxPlaceView(model: model, id: account.id) } label: { label(account) }
                    }
                }
            }
        }
    }

    private func label(_ account: GetTaxReturn.Account) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(account.name)
            let words = model.words(account)
            if !words.isEmpty { Text(words).font(.saldimaCaption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The line that one account goes on.
private struct TaxPlaceView: View {
    let model: TaxReturnModel
    let id: Guid
    @State private var search = ""

    var body: some View {
        List {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
            }
            if let account = model.account(id) {
                if search.isEmpty {
                    if let place = account.place, let line = Int(place.code).flatMap(TaxLine.of), line.hasCopies || line.takesPayer {
                        Section {
                            if line.hasCopies {
                                Stepper(value: copy(place), in: 1...20) {
                                    LabeledContent("Which one of these forms") { Text(place.copy, format: .number) }
                                }
                            }
                            if line.takesPayer {
                                Picker("Name of who paid", selection: isFromParent(place)) {
                                    Text("This account's name").tag(false)
                                    Text("The name of the account it is in").tag(true)
                                }
                            }
                        } header: {
                            Text(model.words(account))
                        }
                    }
                    Section {
                        choice(say("Not on the return"), isChosen: account.place == nil) { nil }
                        choice(say("Only in this report"), isChosen: account.place?.code == "000") { TaxPlace(code: "000") }
                    }
                }
                ForEach(model.forms(for: account, matching: search)) { form in
                    Section(form.title) {
                        ForEach(form.lines) { line in
                            choice(line.name, isChosen: account.place?.code == String(line.code)) { TaxPlace(code: String(line.code)) }
                        }
                    }
                }
            }
        }
        .disabled(model.isWorking)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(model.account(id)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
    }

    private func choice(_ title: String, isChosen: Bool, _ place: @escaping () -> TaxPlace?) -> some View {
        Button { if !isChosen { Task { await model.place(place(), for: id) } } } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer(minLength: Spacing.m)
                if isChosen { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func copy(_ place: TaxPlace) -> Binding<Int> {
        Binding(get: { place.copy }, set: { new in
            var place = place
            place.copy = new
            Task { [place] in await model.place(place, for: id) }
        })
    }

    private func isFromParent(_ place: TaxPlace) -> Binding<Bool> {
        Binding(get: { place.isFromParent }, set: { new in
            var place = place
            place.isFromParent = new
            Task { [place] in await model.place(place, for: id) }
        })
    }
}
