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
    @State private var house: RentalHouse?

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
                    if model.hasHouses { houses }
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
        .sheet(item: $house) { RentalHouseForm(app: app, model: model, house: $0) }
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
            if settings.use != .household, settings.use != .rental { NavigationLink("Goods in stock") { StockView(model: model, settings: $settings) } }
            if settings.use == .household || settings.use == .everything { NavigationLink("IRA and HSA accounts") { SavingsView(model: model, settings: $settings) } }
        } footer: {
            if settings.use == .jointVenture {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Each spouse files a Schedule C with a share of all income and expenses. Both have to work in the business, own it alone together and file one return.")
                    Text("An LLC counts only in a state with community property, such as Texas, when it belongs to the couple alone. The IRS then treats it as a sole proprietorship.")
                }
            }
        }
    }

    private var houses: some View {
        Section {
            ForEach(model.houses) { one in
                Button { open(one) } label: { SaldimaRow(title: one.address, subtitle: model.detail(one)) { EmptyView() } trailing: { EmptyView() } }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
            }
            Button("Add a property") { open(model.newHouse()) }
            NavigationLink("Limit for losses") { RentalLimitView(model: model, settings: $settings) }
        } header: {
            Text("Rental properties")
        } footer: {
            Text("Each property has its own column on Schedule E. Choose the property of an account where you choose its line.")
        }
    }

    private func open(_ new: RentalHouse) {
        model.problem = nil
        house = new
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

/// An amount that may be missing.
private struct MoneyField: View {
    let title: String
    @Binding var amount: Money?
    @State private var text = ""

    var body: some View {
        LabeledContent {
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(!text.isEmpty && TaxReturnModel.money(text) == nil ? Color.saldimaProblem : Color.primary)
        } label: {
            Text(title).layoutPriority(1)
        }
        .onAppear { text = TaxReturnModel.typed(amount) }
        .onChange(of: text) { amount = TaxReturnModel.money(text) }
    }
}

/// Lines 35 and 41 of Schedule C.
private struct StockView: View {
    let model: TaxReturnModel
    @Binding var settings: TaxSettings
    @State private var year: Int

    init(model: TaxReturnModel, settings: Binding<TaxSettings>) {
        (self.model, _settings) = (model, settings)
        _year = State(initialValue: model.year)
    }

    private func amount(_ part: WritableKeyPath<Stock, Money?>) -> Binding<Money?> {
        let key = String(year)
        return Binding(get: { settings.stock(in: year)[keyPath: part] }, set: { new in
            guard new != settings.stock(in: year)[keyPath: part] else { return }
            var stock = settings.stock ?? [:], now = stock[key] ?? Stock()
            now[keyPath: part] = new
            stock[key] = now
            settings.stock = stock
        })
    }

    var body: some View {
        Form {
            Section {
                Picker("Year", selection: $year) {
                    ForEach([model.year + 1, model.year, model.year - 1, model.year - 2], id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
                MoneyField(title: say("On the first day of the year"), amount: amount(\.start)).id("start \(year)")
                MoneyField(title: say("On the last day of the year"), amount: amount(\.end)).id("end \(year)")
            } footer: {
                Text("Count what you have to sell, at what it cost you. What you sold is the first amount and your purchases, less the last amount.")
            }
        }
        .navigationTitle("Goods in stock")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { Task { await model.save(settings) } }
    }
}

/// Which accounts are an IRA or an HSA.
private struct SavingsView: View {
    let model: TaxReturnModel
    @Binding var settings: TaxSettings

    var body: some View {
        Form {
            Section {
                ForEach(model.assets) { account in
                    Picker(account.path, selection: Binding(get: { settings.savings?[account.id.rawValue] }, set: { new in
                        var savings = settings.savings ?? [:]
                        savings[account.id.rawValue] = new
                        settings.savings = savings.isEmpty ? nil : savings
                    })) {
                        Text(TaxReturnModel.name(of: SavingsKind?.none)).tag(SavingsKind?.none)
                        ForEach(SavingsKind.allCases) { Text(TaxReturnModel.name(of: $0)).tag(SavingsKind?.some($0)) }
                    }
                }
            } footer: {
                Text("What you pay into them from your bank can be deducted. A Roth IRA is none of these, and neither is what your employer pays in from your wages.")
            }
        }
        .navigationTitle("IRA and HSA accounts")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { Task { await model.save(settings) } }
    }
}

/// What decides how much of a loss of rented houses counts.
private struct RentalLimitView: View {
    let model: TaxReturnModel
    @Binding var settings: TaxSettings
    @State private var year: Int

    init(model: TaxReturnModel, settings: Binding<TaxSettings>) {
        (self.model, _settings) = (model, settings)
        _year = State(initialValue: model.year)
    }

    private var now: Binding<RentalYear> {
        let key = String(year)
        return Binding(get: { settings.rentalYears?[key] ?? RentalYear() }, set: { settings.rentalYears = (settings.rentalYears ?? [:]).merging([key: $0]) { _, new in new } })
    }

    var body: some View {
        Form {
            Section {
                Picker("Year", selection: $year) {
                    ForEach([model.year + 1, model.year, model.year - 1, model.year - 2], id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
                MoneyField(title: say("Modified adjusted gross income"), amount: now.income).id(year)
                Picker("How you file", selection: now.filing) {
                    ForEach(LossFiling.allCases) { Text(TaxReturnModel.name(of: $0)).tag($0) }
                }
                .pickerStyle(.navigationLink)
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("If you take part in renting out, up to $25,000 of loss counts against your other income. From $100,000 of income it shrinks, and from $150,000 nothing is left of it.")
                    Text("It is the adjusted gross income of your return, without the losses from renting and some deductions. Form 8582 says which.")
                }
            }
        }
        .navigationTitle("Limit for losses")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { Task { await model.save(settings) } }
    }
}

/// A house or apartment that is rented out.
private struct RentalHouseForm: View {
    let app: AppModel
    let model: TaxReturnModel
    @State var house: RentalHouse
    @State private var asksToDelete = false
    @State private var year = 0
    @Environment(\.dismiss) private var dismiss

    private var isNew: Bool { !model.houses.contains { $0.number == house.number } }

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Address", text: $house.address, axis: .vertical)
                    Picker("Kind", selection: $house.kind) {
                        ForEach(RentalKind.allCases) { Text(TaxReturnModel.name(of: $0)).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                }
                Section {
                    Picker("Year", selection: $year) {
                        ForEach([model.year + 1, model.year, model.year - 1, model.year - 2], id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                    number(say("Days rented"), \.rented)
                    number(say("Days you used it"), \.own)
                } footer: {
                    Text("Count only days at a fair rent as rented, and days that your family stayed there as your own. Days of repairs are neither.")
                }
                Section {
                    MoneyField(title: say("Loss from the years before"), amount: Binding(get: { house.carried?[String(year)] }, set: { new in
                        var carried = house.carried ?? [:]
                        carried[String(year)] = new
                        house.carried = carried.isEmpty ? nil : carried
                    }))
                    .id(year)
                    Toggle("No limit for its losses", isOn: Binding(get: { house.isFree == true }, set: { house.isFree = $0 ? true : nil }))
                } footer: {
                    Text("There is no limit if guests stay 7 days or less on average and you work in it regularly and substantially, or if real estate is your main work. Ask your tax adviser if you are not sure.")
                }
                if !isNew {
                    Section {
                        Button("Delete", role: .destructive) { asksToDelete = true }
                            .confirmationDialog(say("Delete \(house.address)?"), isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { Task { if await model.delete(house) { dismiss() } } }
                            } message: {
                                Text("What is in your book stays.")
                            }
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(isNew ? say("New") : house.address)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.save(house) { dismiss() } } }.disabled(house.address.trimmingCharacters(in: .whitespaces).isEmpty || model.isWorking)
                }
            }
            .onAppear { if year == 0 { year = model.year } }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
    }

    private func number(_ title: String, _ part: WritableKeyPath<RentalDays, Int>) -> some View {
        LabeledContent(title) {
            TextField("0", value: Binding(get: { house.days[String(year)]?[keyPath: part] ?? 0 }, set: { new in
                var days = house.days[String(year)] ?? RentalDays(rented: 0)
                days[keyPath: part] = new
                house.days[String(year)] = days
            }), format: .number)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
        }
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
                                if model.isRental(place), !model.houses.isEmpty {
                                    Picker("Property", selection: copy(place)) {
                                        ForEach(model.houses) { Text($0.address).tag($0.number) }
                                        if !model.houses.contains(where: { $0.number == place.copy }) { Text(say("Property \(String(place.copy))")).tag(place.copy) }
                                    }
                                } else {
                                    Stepper(value: copy(place), in: 1...20) {
                                        LabeledContent("Which one of these forms") { Text(place.copy, format: .number) }
                                    }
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
                            choice(line.name, isChosen: now?.code == String(line.code)) { model.place(String(line.code), after: now) }
                        }
                    }
                }
                let extras = model.extras(for: account, matching: search)
                ForEach(["Schedule C", "Schedule E"], id: \.self) { form in
                    let own = extras.filter { $0.form == form }
                    if !own.isEmpty {
                        Section {
                            ForEach(own) { extra in choice(extra.name, isChosen: now?.code == extra.rawValue) { model.place(extra.rawValue, after: now) } }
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
