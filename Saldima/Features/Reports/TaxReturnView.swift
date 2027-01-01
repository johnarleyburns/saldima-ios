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
    /// As it is typed.
    @State private var settings = TaxSettings()
    /// They come from the book once. Coming back from a choice must not undo it.
    @State private var hasSettings = false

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
                if model.kind == .person {
                    use
                    Section {
                        NavigationLink { TaxGuessView(model: model) } label: { Label("Suggest lines for all accounts", systemImage: "wand.and.sparkles") }
                    } footer: {
                        Text("Saldima goes by the names of the accounts. You check the list before anything is changed, and accounts that have a line keep it.")
                    }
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
        .onChange(of: model.isKnown, initial: true) {
            guard model.isKnown, !hasSettings else { return }
            (settings, hasSettings) = (model.settings, true)
        }
        .onDisappear {
            Task {
                await model.saveFiler()
                if hasSettings { await model.save(settings) }
            }
        }
    }

    @ViewBuilder private var use: some View {
        Section {
            Picker("This book is for", selection: Binding(get: { settings.use }, set: { new in
                settings.use = new
                Task { await model.save(settings) }
            })) {
                ForEach(TaxUse.allCases) { Text(TaxReturnModel.name(of: $0)).tag($0) }
            }
            .pickerStyle(.navigationLink)
            if settings.use == .jointVenture {
                TextField("First spouse", text: $settings.first).onSubmit { Task { await model.save(settings) } }
                TextField("Second spouse", text: $settings.second).onSubmit { Task { await model.save(settings) } }
                Stepper(value: $settings.share, in: 1...99) {
                    LabeledContent(TaxReturnModel.names(of: settings)[0]) { Text(Double(settings.share) / 100, format: .percent) }
                }
                LabeledContent(TaxReturnModel.names(of: settings)[1]) { Text(Double(100 - settings.share) / 100, format: .percent) }
            }
            if settings.use != .household, settings.use != .rental {
                Picker("Meals that count", selection: $settings.meals) {
                    ForEach([50, 80, 100], id: \.self) { Text(Double($0) / 100, format: .percent).tag($0) }
                }
            }
        } footer: {
            if settings.use == .jointVenture {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Each spouse files a Schedule C with a share of all income and expenses. Both have to work in the business, own it alone together and file one return.")
                    Text("An LLC counts only in a state with community property, such as Texas, when it belongs to the couple alone. The IRS then treats it as a sole proprietorship.")
                }
            }
        }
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

/// A line for each account that has none, to look at before it counts.
private struct TaxGuessView: View {
    let model: TaxReturnModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
            }
            if let guesses = model.guesses {
                if guesses.isEmpty { Text("Every account has a line.").foregroundStyle(.secondary) }
                section(say("Please check these"), model.unsure)
                section(say("On the return"), model.placed)
                section(say("Not on the return"), model.left)
            } else if model.problem == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .disabled(model.isWorking)
        .navigationTitle("Suggested lines")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Use these") { Task { if await model.applyGuesses() { dismiss() } } }.disabled(!model.hasPlaces || model.isWorking)
            }
        }
        .announces(model.problem)
        // Coming back from an account keeps what was changed there.
        .task { if model.guesses == nil { await model.guess() } }
    }

    @ViewBuilder private func section(_ title: String, _ guesses: [GuessTaxPlaces.Guess]) -> some View {
        if !guesses.isEmpty {
            Section(title) {
                ForEach(guesses) { guess in
                    NavigationLink { TaxPlaceView(model: model, id: guess.id, isGuess: true) } label: {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(guess.account.path)
                            Text(guess.place.map(model.words) ?? say("Not on the return")).font(.saldimaCaption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// The line that one account goes on.
private struct TaxPlaceView: View {
    let model: TaxReturnModel
    let id: Guid
    /// It changes a suggestion, and not yet the book.
    var isGuess = false
    @State private var search = ""

    var body: some View {
        List {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
            }
            if let account = model.account(id) {
                let now = isGuess ? model.guess(for: id)?.place : account.place
                let line = now.flatMap { Int($0.code) }.flatMap(TaxLine.of)
                let hasCopies = line?.hasCopies == true || now.flatMap { TaxExtra(rawValue: $0.code) } != nil
                if search.isEmpty {
                    if let place = now, hasCopies || line?.takesPayer == true {
                        Section {
                            if hasCopies {
                                Stepper(value: copy(place), in: 1...20) {
                                    LabeledContent("Which one of these forms") { Text(place.copy, format: .number) }
                                }
                            }
                            if line?.takesPayer == true {
                                Picker("Name of who paid", selection: isFromParent(place)) {
                                    Text("This account's name").tag(false)
                                    Text("The name of the account it is in").tag(true)
                                }
                            }
                        } header: {
                            Text(model.words(place))
                        }
                    }
                    Section {
                        choice(say("Not on the return"), isChosen: now == nil) { nil }
                        choice(say("Only in this report"), isChosen: now?.code == "000") { TaxPlace(code: "000") }
                    }
                }
                ForEach(model.forms(for: account, matching: search)) { form in
                    Section(form.title) {
                        ForEach(form.lines) { line in
                            choice(line.name, isChosen: now?.code == String(line.code)) { TaxPlace(code: String(line.code)) }
                        }
                    }
                }
                let extras = model.extras(for: account, matching: search)
                ForEach(["Schedule C", "Schedule E"], id: \.self) { form in
                    let own = extras.filter { $0.form == form }
                    if !own.isEmpty {
                        Section {
                            ForEach(own) { extra in choice(extra.name, isChosen: now?.code == extra.rawValue) { TaxPlace(code: extra.rawValue) } }
                        } header: {
                            if form == "Schedule C" { Text("More lines of Schedule C") } else { Text(form) }
                        } footer: {
                            Text("Tax programs have no number for these, so they are in the report but not in the TXF file.")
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
        Button { if !isChosen { put(place()) } } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer(minLength: Spacing.m)
                if isChosen { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func put(_ place: TaxPlace?) {
        if isGuess { model.change(id, to: place) } else { Task { await model.place(place, for: id) } }
    }

    private func copy(_ place: TaxPlace) -> Binding<Int> {
        Binding(get: { place.copy }, set: { new in
            var place = place
            place.copy = new
            put(place)
        })
    }

    private func isFromParent(_ place: TaxPlace) -> Binding<Bool> {
        Binding(get: { place.isFromParent }, set: { new in
            var place = place
            place.isFromParent = new
            put(place)
        })
    }
}
