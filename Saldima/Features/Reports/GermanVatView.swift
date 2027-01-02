// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Which accounts count on the German return for value added tax, and where.
struct GermanVatView: View {
    @State private var model: GermanVatModel

    init(model: GermanVatModel) { _model = State(initialValue: model) }

    var body: some View {
        List {
            if model.accounts != nil {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {} footer: {
                    Text("Each account can count for one number of the form. Accounts for sales and purchases go on the lines for the amounts, and accounts for tax on those for the tax. At 19 % and 7 % the form works out the tax itself.")
                }
                ForEach(GetTaxReturn.Account.Side.allCases, id: \.self) { side in
                    let accounts = model.accounts(on: side)
                    if !accounts.isEmpty {
                        Section(TaxReturnModel.name(of: side)) {
                            ForEach(accounts) { account in
                                NavigationLink { GermanVatPlaceView(model: model, id: account.id) } label: { label(account) }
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
        .navigationTitle("Accounts on the form")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
        .task { await model.load() }
    }

    private func label(_ account: GetVatPlaces.Account) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(account.name)
            if let number = account.number { Text(GermanVatModel.words(of: number)).font(.saldimaCaption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The number that one account counts for.
private struct GermanVatPlaceView: View {
    let model: GermanVatModel
    let id: Guid
    @State private var search = ""

    var body: some View {
        List {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
            }
            if let account = model.account(id) {
                if search.isEmpty { Section { choice(say("Not on the form"), nil, now: account.number) } }
                ForEach(model.sections(matching: search)) { section in
                    Section(section.title) {
                        ForEach(section.lines) { choice(GermanVatModel.words($0), $0.id, now: account.number) }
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

    private func choice(_ title: String, _ number: Int?, now: Int?) -> some View {
        Button { Task { await model.place(number, for: id) } } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer(minLength: Spacing.m)
                if number == now { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
        }
        .accessibilityAddTraits(number == now ? .isSelected : [])
    }
}
