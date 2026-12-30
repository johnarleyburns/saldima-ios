// SPDX-License-Identifier: AGPL-3.0-only
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Every report, in GnuCash's groups.
struct ReportsView: View {
    @Bindable var model: SavedReportsModel
    @State private var isPicking = false

    var body: some View {
        List {
            if !model.reports.isEmpty {
                Section("Saved") {
                    ForEach(model.reports) { saved in
                        NavigationLink(value: Route.savedReport(saved)) {
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                Text(saved.name)
                                if saved.name != ReportModel.title(of: saved.report) { Text(ReportModel.title(of: saved.report)).font(.saldimaCaption).foregroundStyle(.secondary) }
                            }
                        }
                        .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.delete(saved) } } }
                    }
                }
            }
            ForEach(ReportModel.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.reports) { NavigationLink(ReportModel.title(of: $0), value: Route.report($0)) }
                }
            }
        }
        .navigationTitle("Reports")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .toolbar {
            Menu("Saved reports", systemImage: "ellipsis") {
                Button("Take in from GnuCash", systemImage: "square.and.arrow.down") { isPicking = true }
                if let file = model.file {
                    ShareLink(item: SavedReportsFile(text: file), preview: SharePreview(SavedReportsModel.fileName, image: Image(systemName: "doc.text"))) {
                        Label("For GnuCash", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { Task { await model.takeIn(BookFile.contents(of: url)) } }
        }
        .alert("Saved reports", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.notice ?? "")
        }
    }
}

struct ReportView: View {
    let app: AppModel
    let overview: OverviewModel
    private let session: Session?
    @State private var model: ReportModel
    /// From a table, in which a line cannot be a link by itself.
    @State private var opened: Route?
    @State private var showsOptions = false
    @State private var isPrinting = false
    @State private var asksForLots = false
    @State private var lotTrouble: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    init(app: AppModel, session: Session, report: ReportName, account: Guid? = nil) {
        self.app = app
        self.session = session
        overview = session.overview
        _model = State(initialValue: session.report(report, of: account))
    }

    init(app: AppModel, session: Session, saved: SavedReport) {
        self.app = app
        self.session = session
        overview = session.overview
        _model = State(initialValue: session.report(saved))
    }

    /// About one customer or job, opened from there.
    init(app: AppModel, overview: OverviewModel, model: ReportModel) {
        self.app = app
        self.overview = overview
        session = nil
        _model = State(initialValue: model)
    }

    var body: some View {
        List {
            if model.report.isBudget {
                budget
            } else {
                Section {
                    if model.isOfOneAccount {
                        NavigationLink {
                            ReportAccountView(accounts: overview.overview?.accounts.filter { !$0.placeholder && (model.report != .averageCost || $0.isShares == true) } ?? [], chosen: $model.account)
                        } label: {
                            LabeledContent("Account", value: model.account.flatMap { overview.account($0)?.path } ?? say("Choose"))
                        }
                    }
                    if model.report == .priceChart, model.units.count > 1 {
                        Picker("Share or currency", selection: $model.unit) {
                            ForEach(model.units.filter { $0 != model.priceCurrency }) { Text(model.name(of: $0)).tag(UnitCard?.some($0)) }
                        }
                    }
                    period
                    if model.report == .taxReturn, let session {
                        NavigationLink("Accounts on the return") { TaxReturnView(app: app, model: session.taxReturn()) }
                    }
                }
            }
            if model.isKnown {
                if let picture = model.picture { Section { ReportChart(picture: picture, title: model.title) } }
                if let nothing = model.nothingToDraw { Text(nothing).foregroundStyle(.secondary) }
                Section {
                    // With very large letters there is no room for a table.
                    if model.isSideBySide, !typeSize.isAccessibilitySize {
                        ReportGrid(columns: model.columns, rows: model.rows) { row in
                            if let transaction = row.transaction { return { opened = .transaction(transaction) } }
                            return row.account.flatMap { overview.account($0) }.map { account in { opened = .account(account.id) } }
                        }
                    } else {
                        ForEach(model.rows) { row($0) }
                    }
                } footer: {
                    if let caveat = model.caveat { Text(caveat) }
                }
                if model.canMakeLots {
                    Section {
                        Button("Put shares into lots") { asksForLots = true }
                            .confirmationDialog("Put shares into lots?", isPresented: $asksForLots, titleVisibility: .visible) {
                                Button("Put into lots") {
                                    Task {
                                        lotTrouble = await model.makeLots()
                                        await overview.refreshAfterChange()
                                    }
                                }
                            } message: {
                                Text("What was sold comes from the oldest shares. A sale from several lots is divided, and all amounts stay the same.")
                            }
                    } footer: {
                        if let lotTrouble { Text(lotTrouble).foregroundStyle(Color.saldimaProblem) }
                    }
                }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(model.title)
        .navigationSubtitle(model.covers)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Share", systemImage: "square.and.arrow.up") {
                    Button("PDF", systemImage: "doc.richtext") { isPrinting = true }
                    ShareLink(item: CsvFile(text: model.csv, name: model.title), preview: SharePreview(model.title, image: Image(systemName: "tablecells"))) {
                        Label("Spreadsheet (CSV)", systemImage: "tablecells")
                    }
                    if let txf = model.txf {
                        ShareLink(item: TxfFile(text: txf, name: model.title), preview: SharePreview(model.title, image: Image(systemName: "doc.text"))) {
                            Label("For tax software (TXF)", systemImage: "doc.text")
                        }
                    }
                }
                .disabled(!model.isKnown)
            }
        }
        .task(id: model.question) { await model.load() }
        .onChange(of: overview.changes) { Task { await model.load() } }
        .navigationDestination(item: $opened) { route in
            if let session {
                switch route {
                case .account(let id): if let account = overview.account(id) { ActivityView(app: app, session: session, account: account) }
                case .transaction(let header): TransactionView(app: app, session: session, model: session.transaction(header))
                default: EmptyView()
                }
            }
        }
        .sheet(isPresented: $showsOptions) { ReportOptionsView(app: app, accounts: overview.overview?.accounts ?? [], model: model, saved: session?.savedReports) }
        .sheet(isPresented: $isPrinting) { ReportPrintView(app: app, model: model) }
    }

    /// Which budget, and which of its periods.
    @ViewBuilder private var budget: some View {
        if let shown = model.budget, model.hasPeriods || model.budgets.count > 1 {
            Section {
                if model.budgets.count > 1 {
                    Picker("Budget", selection: Binding(get: { shown.id }, set: { model.chooseBudget($0) })) {
                        ForEach(model.budgets) { Text($0.name).tag($0.id) }
                    }
                }
                if model.hasPeriods {
                    Picker(model.hasRange ? say("From") : say("Period"), selection: $model.firstPeriod) { periods(of: shown) }
                    if model.hasRange { Picker("To", selection: $model.lastPeriod) { periods(of: shown) } }
                }
            }
        }
    }

    private func periods(of budget: BudgetCard) -> some View {
        ForEach(budget.periods.indices, id: \.self) { Text(model.title(ofPeriod: $0)).tag($0) }
    }

    @ViewBuilder private var period: some View {
        Picker(model.isOfOneDay ? say("As of") : say("Period"), selection: Binding(get: { model.period }, set: { model.choose($0) })) {
            ForEach(model.periods) { Text(model.name(of: $0)).tag($0) }
        }
        if model.period == .custom {
            if !model.isOfOneDay { DatePicker("From", selection: $model.pickedFrom, displayedComponents: .date) }
            DatePicker(model.isOfOneDay ? say("Day") : say("To"), selection: $model.pickedTo, displayedComponents: .date)
        }
    }

    @ViewBuilder private func row(_ row: ReportModel.Row) -> some View {
        if let transaction = row.transaction {
            NavigationLink(value: Route.transaction(transaction)) { words(row) }
        } else if let id = row.account, overview.account(id) != nil {
            NavigationLink(value: Route.account(id)) { words(row) }
        } else {
            words(row)
        }
    }

    /// A transaction: its details below its name, and the balance below its amount.
    @ViewBuilder private func line(_ row: ReportModel.Row) -> some View {
        let names = VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(row.title)
            if !row.detail.isEmpty { Text(row.detail).font(.saldimaCaption).foregroundStyle(.secondary) }
        }
        let amounts = { (alignment: HorizontalAlignment) in
            VStack(alignment: alignment, spacing: Spacing.xs) {
                Text(row.amounts.first ?? "").font(.saldimaRowAmount)
                if !row.balance.isEmpty { Text(row.balance).font(.saldimaCaption).foregroundStyle(.secondary) }
            }
        }
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    names
                    Spacer(minLength: Spacing.m)
                    amounts(.trailing).fixedSize()
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    names
                    amounts(.leading)
                }
            }
            // As wide as the row, so that they stand below the amount.
            ForEach(row.parts.indices, id: \.self) { index in
                LabeledContent(row.parts[index].title, value: row.parts[index].amount).font(.saldimaCaption)
            }
        }
        .fontWeight(row.isHeading || row.isTotal ? .semibold : nil)
    }

    /// Below the name, what is in the account in its own unit.
    private func named(_ row: ReportModel.Row) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(row.title)
            if !row.detail.isEmpty { Text(row.detail).font(.saldimaCaption).foregroundStyle(.secondary) }
        }
    }

    /// With more than one amount, each stands below the name with its own column's name.
    @ViewBuilder private func words(_ row: ReportModel.Row) -> some View {
        let columns = model.columns
        Group {
            if model.hasDetails {
                line(row)
            } else if columns.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        named(row)
                        Spacer(minLength: Spacing.m)
                        Text(row.amounts.first ?? "").font(.saldimaRowAmount).fixedSize()
                    }
                    VStack(alignment: .leading) {
                        named(row)
                        Text(row.amounts.first ?? "").font(.saldimaRowAmount)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    named(row)
                    ForEach(Array(zip(columns, row.amounts).enumerated()), id: \.offset) { _, one in
                        if !one.1.isEmpty { LabeledContent(one.0) { Text(one.1).font(.saldimaRowAmount) }.font(.saldimaCaption) }
                    }
                }
            }
        }
        .fontWeight(row.isHeading || row.isTotal ? .semibold : nil)
        // Not deeper, or no room is left for the name.
        .padding(.leading, CGFloat(min(row.depth, 4)) * Spacing.s)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.isHeading ? .isHeader : [])
    }
}

/// What can be chosen for this report. It changes at once.
private struct ReportOptionsView: View {
    let app: AppModel
    let accounts: [Overview.Account]
    @Bindable var model: ReportModel
    /// Nil for one that belongs to a customer.
    let saved: SavedReportsModel?
    @State private var asksForName = false
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    private var hasTable: Bool { !model.hasDetails && !model.report.isPortfolio && ![.shareLots, .averageCost, .trialBalance, .equityStatement, .cashFlow, .transactionBreakdown].contains(model.report) }
    private var choosesAccounts: Bool { model.report == .equityStatement || model.report == .cashFlow }
    private var isIncome: Bool { model.report == .incomeStatement || model.report == .profitAndLoss || model.report == .budgetIncome }
    private var parts: [StatementPart] {
        model.report == .balanceSheet ? [.assets, .liabilities, .equity] : isIncome ? [.income, .expenses] : []
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.report.isLedger { LedgerOptions(report: model.report, accounts: accounts, choices: $model.ledger) }
                if model.report.isChart { ChartOptionsForm(model: model, accounts: accounts) }
                if model.report == .party {
                    Section {
                        Toggle("Count days from the invoice's own date", isOn: $model.isAgedByPosting)
                        Toggle("Tax", isOn: $model.showsTax)
                    }
                }
                if model.report == .customerSummary { customers }
                if model.report.isPortfolio { portfolio }
                if model.report == .shareLots { lots }
                if model.report == .averageCost {
                    Section { Toggle("Costs of buying are part of the cost", isOn: $model.capitalizes) } footer: {
                        Text("Otherwise they are taken from the gain at once.")
                    }
                }
                if model.report == .taxReturn { tax }
                if model.report.isBudget { budget }
                if hasTable { table }
                if model.report == .transactionBreakdown {
                    Section {
                        TextField("Words in the description", text: $model.choices.words).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Stepper(value: $model.choices.mostColumns, in: 2...50) {
                            LabeledContent("Columns, at most") { Text(model.choices.mostColumns, format: .number) }
                        }
                    } footer: {
                        Text("There is a column for each account that the transactions touch.")
                    }
                }
                if choosesAccounts {
                    Section {
                        NavigationLink {
                            ReportAccountsView(accounts: accounts, chosen: $model.choices.accounts)
                        } label: {
                            LabeledContent("Accounts", value: model.choices.accounts.map { "\($0.count)" } ?? say("Usual", about: "accounts of a report"))
                        }
                        if model.report == .cashFlow, model.choices.accounts != nil {
                            Toggle("And the accounts in them", isOn: $model.choices.includesChildren)
                        }
                    }
                }
                if model.report == .trialBalance {
                    Section {
                        Picker("Kind", selection: $model.choices.trial) {
                            Text("As the book is").tag(ReportChoices.Trial.current)
                            Text("Before adjusting and closing").tag(ReportChoices.Trial.beforeAdjusting)
                            Text("Work sheet for the end of a year").tag(ReportChoices.Trial.workSheet)
                        }
                        .pickerStyle(.inline)
                    }
                }
                if model.report == .trialBalance || model.report == .equityStatement || isIncome && !model.report.isBudget { pattern(say("Closing entries"), $model.choices.closing) }
                if model.hasOtherUnits, !hasTable { Section { prices } }
                if model.report == .trialBalance { pattern(say("Adjusting entries"), $model.choices.adjusting) }
                if !parts.isEmpty {
                    Section {
                        DisclosureGroup("Titles and totals") {
                            ForEach(parts) { part in
                                Toggle(say("Title: \(ReportModel.title(of: part))"), isOn: shown(part, \.untitled))
                                Toggle(say("Total: \(ReportModel.title(of: part))"), isOn: shown(part, \.untotalled))
                            }
                        }
                    }
                }
                Section {
                    if model.isChanged { Button("Reset the options") { model.resetOptions() } }
                    if let saved {
                        Button("Save this report") {
                            name = saved.suggestion(for: model)
                            asksForName = true
                        }
                        .alert("Save this report", isPresented: $asksForName) {
                            TextField("Name", text: $name)
                            Button("Save") { Task { if await saved.save(model, as: name) { dismiss() } } }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("It keeps its options and its period, and stands above the other reports.")
                        }
                    }
                } footer: {
                    if let problem = saved?.problem { Text(problem).foregroundStyle(Color.saldimaProblem) }
                }
            }
            .roomyPickers()
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
    }

    @ViewBuilder private var budget: some View {
        switch model.report {
        case .budgetReport:
            Section {
                Picker("Levels", selection: $model.choices.levels) {
                    Text("All").tag(Int?.none)
                    ForEach(1..<7) { Text($0, format: .number).tag(Int?.some($0)) }
                }
                Toggle("Deeper accounts at the last level", isOn: $model.choices.isFlat)
                Toggle("Unused accounts", isOn: $model.choices.showsUnused)
                NavigationLink {
                    ReportAccountsView(accounts: accounts, chosen: $model.choices.accounts)
                } label: {
                    LabeledContent("Accounts", value: model.choices.accounts.map { "\($0.count)" } ?? say("Usual", about: "accounts of a report"))
                }
                Toggle("And the accounts in them", isOn: $model.choices.includesChildren)
            }
        case .budgetChart:
            Section {
                Picker("Drawn as", selection: $model.chart.look) {
                    Text("Bars").tag(ChartChoices.Look.bars)
                    Text("Line").tag(ChartChoices.Look.line)
                }
                Toggle("Each period with all before it", isOn: $model.budgeting.addsUp)
                Picker("Account", selection: $model.budgeting.account) {
                    Text("Expenses").tag(Guid?.none)
                    ForEach(accounts, id: \.id) { Text($0.path).tag(Guid?.some($0.id)) }
                }
                .pickerStyle(.navigationLink)
            }
        case .budgetBalance:
            Section { Toggle("What there was before, and what is new", isOn: $model.budgeting.tellsNew) }
        default: EmptyView()
        }
    }

    private var tax: some View {
        Section {
            Toggle("Every transaction", isOn: $model.tax.showsTransactions)
            Toggle("Lines without any money", isOn: $model.tax.showsUnused)
            Toggle("Estimated taxes with the year they are for", isOn: $model.tax.movesEstimates)
            NavigationLink {
                ReportAccountsView(accounts: accounts.filter { ["INCOME", "EXPENSE"].contains($0.type) }, chosen: $model.tax.accounts)
            } label: {
                LabeledContent("Accounts", value: model.tax.accounts.map { "\($0.count)" } ?? say("Usual", about: "accounts of a report"))
            }
        } footer: {
            Text("What is paid from March to the end of February counts for the year in which March was.")
        }
    }

    @ViewBuilder private var portfolio: some View {
        if model.report == .investmentGains {
            Section {
                Picker("When some are sold", selection: $model.portfolio.basis) {
                    ForEach(PortfolioChoices.Basis.allCases) { Text(ReportModel.name(of: $0)).tag($0) }
                }
                Picker("Fees", selection: $model.portfolio.fees) {
                    ForEach(PortfolioChoices.Fees.allCases) { Text(ReportModel.name(of: $0)).tag($0) }
                }
            }
        }
        Section {
            NavigationLink {
                ReportAccountsView(accounts: accounts.filter { $0.isShares == true }, chosen: $model.portfolio.accounts)
            } label: {
                LabeledContent("Accounts", value: model.portfolio.accounts.map { "\($0.count)" } ?? say("All"))
            }
            Picker("Price", selection: $model.portfolio.prices) {
                ForEach([ReportChoices.Prices.nearest, .before, .latest]) { Text(ReportModel.name(of: $0)).tag($0) }
            }
            Toggle("Prices from the list first", isOn: $model.portfolio.prefersList)
            Toggle("Shares that are all sold", isOn: $model.portfolio.showsEmpty)
        } footer: {
            Text("Without a price in the list, the one that was paid last counts.")
        }
    }

    private var lots: some View {
        Section {
            NavigationLink {
                ReportAccountsView(accounts: accounts.filter { $0.isShares == true }, chosen: $model.lots.accounts)
            } label: {
                LabeledContent("Accounts", value: model.lots.accounts.map { "\($0.count)" } ?? say("All"))
            }
            Picker("Price", selection: $model.lots.prices) {
                ForEach([ReportChoices.Prices.before, .nearest, .latest]) { Text(ReportModel.name(of: $0)).tag($0) }
            }
            Toggle("Lots that are all sold", isOn: $model.lots.showsClosed)
        } footer: {
            Text("What was bought in more than one step counts from the last one.")
        }
    }

    private var customers: some View {
        Section {
            Picker("In order of", selection: $model.customers.order) {
                ForEach(CustomerChoices.Order.allCases) { Text(ReportModel.name(of: $0)).tag($0) }
            }
            Toggle("Last ones first", isOn: $model.customers.isDescending)
            Toggle("Costs", isOn: $model.customers.showsCosts)
            Toggle("Customers without sales", isOn: $model.customers.showsUnused)
            Toggle("Customers no longer active", isOn: $model.customers.showsInactive)
        }
    }

    private var prices: some View {
        Picker("Other currencies and shares", selection: $model.prices) {
            ForEach(ReportChoices.Prices.allCases) { Text(ReportModel.name(of: $0)).tag($0) }
        }
        .pickerStyle(.navigationLink)
    }

    @ViewBuilder private var table: some View {
        let isSideBySide = model.canBeSideBySide && model.choices.step != nil
        if model.canBeSideBySide {
            Section {
                Picker("Side by side", selection: $model.choices.step) {
                    Text("None").tag(ChartChoices.Step?.none)
                    ForEach(ChartChoices.Step.allCases.filter { $0 != .day }) { Text(ReportModel.name(of: $0)).tag(ChartChoices.Step?.some($0)) }
                }
                if isSideBySide {
                    Toggle("Newest first", isOn: $model.choices.isNewestFirst)
                    if isIncome { Toggle("A column for all of it too", isOn: $model.choices.hasWhole) }
                }
            }
        }
        Section {
            Picker("Levels", selection: $model.choices.levels) {
                Text("All").tag(Int?.none)
                ForEach(1..<7) { Text($0, format: .number).tag(Int?.some($0)) }
            }
            if model.report != .accountSummary, !isSideBySide {
                Toggle("Deeper accounts at the last level", isOn: $model.choices.isFlat)
            }
            Picker("Accounts with others in them", selection: $model.choices.parents) {
                Text("Their own amount").tag(ReportChoices.Parents.own)
                Text("With what is in them").tag(ReportChoices.Parents.total)
                if !isSideBySide { Text("No amount").tag(ReportChoices.Parents.hidden) }
            }
            if !isSideBySide { Toggle("Subtotals", isOn: $model.choices.hasSubtotals) }
            Toggle("Unused accounts", isOn: $model.choices.showsUnused)
            Toggle("Leave zeros blank", isOn: $model.choices.blanksZeros)
            if model.hasOtherUnits {
                prices
                if !isSideBySide { Toggle("What is in them, in their own unit", isOn: $model.choices.showsOwnUnits) }
            }
            if model.report == .balanceSheet, !isSideBySide { Toggle("Equity after liabilities", isOn: $model.choices.hasEquityLast) }
            if isIncome, !isSideBySide { Toggle("Income before expenses", isOn: $model.choices.hasIncomeFirst) }
        }
    }

    private func pattern(_ title: String, _ pattern: Binding<ReportChoices.Pattern>) -> some View {
        Section {
            DisclosureGroup(title) {
                TextField("Words in the description", text: pattern.text).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Capitals count", isOn: pattern.isCaseSensitive)
                Toggle("Regular expression", isOn: pattern.isRegularExpression)
            }
        }
    }

    private func shown(_ part: StatementPart, _ path: WritableKeyPath<ReportChoices, Set<StatementPart>>) -> Binding<Bool> {
        Binding(get: { !model.choices[keyPath: path].contains(part) }, set: { isShown in
            if isShown { model.choices[keyPath: path].remove(part) } else { model.choices[keyPath: path].insert(part) }
        })
    }
}

/// The one account that a report is about. A tap takes it and goes back.
private struct ReportAccountView: View {
    let accounts: [Overview.Account]
    @Binding var chosen: Guid?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(accounts, id: \.id) { account in
            Button {
                chosen = account.id
                dismiss()
            } label: {
                HStack {
                    Text(account.path).foregroundStyle(Color.primary)
                    Spacer(minLength: Spacing.m)
                    if account.id == chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
            }
            .accessibilityAddTraits(account.id == chosen ? .isSelected : [])
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Which accounts a report is about. With none chosen it takes its usual ones.
struct ReportAccountsView: View {
    let accounts: [Overview.Account]
    @Binding var chosen: Set<Guid>?

    var body: some View {
        List {
            Section { Button("Take the usual ones") { chosen = nil }.disabled(chosen == nil) }
            Section {
                ForEach(accounts, id: \.id) { account in
                    Toggle(isOn: Binding(get: { chosen?.contains(account.id) ?? false }, set: { isOn in
                        var new = chosen ?? []
                        if isOn { new.insert(account.id) } else { new.remove(account.id) }
                        chosen = new.isEmpty ? nil : new
                    })) {
                        VStack(alignment: .leading) {
                            Text(account.name)
                            if account.path != account.name { Text(account.path).font(.saldimaCaption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReportPrintView: View {
    let app: AppModel
    let model: ReportModel
    @State private var pdf: Data?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutDirection) private var direction
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            Group {
                if let pdf { PdfView(pdf: pdf).ignoresSafeArea(edges: .bottom) } else { ProgressView() }
            }
            .navigationTitle("Print or send")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { if let pdf { PdfFile(data: pdf, name: model.title).link } }
            }
        }
        .coveredWhenAway(app)
        .onAppear { pdf = PagePrinter.pdf(model.html(isRightToLeft: direction == .rightToLeft), isLetter: locale.measurementSystem == .us) }
    }
}

private struct CsvFile: Transferable {
    let text: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        // The mark at the start tells Excel that it is UTF-8.
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data(("\u{FEFF}" + $0.text).utf8) }
            .suggestedFileName { $0.name + ".csv" }
    }
}

/// The saved reports, as desktop GnuCash keeps them.
private struct SavedReportsFile: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { Data($0.text.utf8) }.suggestedFileName(SavedReportsModel.fileName)
    }
}

/// What programs for tax returns read.
private struct TxfFile: Transferable {
    let text: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "txf") ?? .plainText) { Data($0.text.utf8) }
            .suggestedFileName { $0.name + ".txf" }
    }
}
