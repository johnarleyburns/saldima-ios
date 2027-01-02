// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// One account, newest first.
struct ActivityView: View {
    let app: AppModel
    let session: Session
    @State private var model: ActivityModel
    @State private var entry: EntryModel?
    @State private var form: AccountFormModel?
    @State private var trade: TradeModel?
    @State private var importing: ImportModel?
    @State private var reconciling: ReconcileModel?
    @State private var checks: CheckModel?
    @State private var showsLots = false
    @State private var showsFilter = false

    init(app: AppModel, session: Session, account: Overview.Account) {
        self.app = app
        self.session = session
        _model = State(initialValue: session.activity(of: account))
    }

    var body: some View {
        content
            .navigationTitle(now?.name ?? model.account.name)
            .navigationSubtitle(model.balance ?? "")
            .task { await model.load() }
            .onChange(of: session.overview.changes) { Task { await model.refreshAfterChange() } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New entry", systemImage: "plus") {
                        if model.account.isShares == true { trade = session.trade(in: model.account) } else { entry = session.newEntry(in: model.account) }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Filter", systemImage: "line.3.horizontal.decrease") { showsFilter = true }
                        if model.hasStatements {
                            Button("Import statements", systemImage: "square.and.arrow.down") {
                                importing = session.importing(to: model.account.id)
                            }
                        }
                        if model.canReconcile {
                            Button("Reconcile", systemImage: "checkmark.circle") { reconciling = session.reconciling(model.account) }
                        }
                        NavigationLink(value: Route.register(model.account.id)) { Label("Print or export", systemImage: "printer") }
                        if model.account.type == "BANK" { Button("Print checks", systemImage: "banknote") { checks = session.checks(of: model.account.id) } }
                        if LotsModel.fits(model.account) { Button("Lots", systemImage: "square.stack.3d.up") { showsLots = true } }
                        if let now { Button("Edit account", systemImage: "pencil") { form = session.form(for: now) } }
                    }
                }
            }
            .searchable(text: $model.filter.words, placement: .navigationBarDrawer(displayMode: .automatic))
            .autocorrectionDisabled()
            .task(id: model.question(after: session.overview.changes)) {
                // Not for every letter.
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await model.look(session.overview.overview?.accounts ?? [])
            }
            .sheet(isPresented: $showsFilter) { ActivityFilterView(app: app, model: model) }
            .sheet(isPresented: $showsLots) { LotsView(app: app, model: session.lots(of: model.account)) }
            .sheet(item: $checks) { ChecksView(app: app, model: $0) }
            .sheet(item: $trade) { TradeView(app: app, model: $0) }
            .sheet(item: $form) { AccountFormView(app: app, model: $0) }
            .sheet(item: $entry) { EntryView(app: app, model: $0) }
            .sheet(item: $importing) { ImportView(app: app, model: $0) }
            .sheet(item: $reconciling) { ReconcileView(app: app, session: session, model: $0) }
    }

    /// As it is by now: it may have another name, or be gone.
    private var now: Overview.Account? { session.overview.account(model.account.id) }

    @ViewBuilder private var content: some View {
        if let activity = model.activity {
            List {
                if let staleness = model.staleness {
                    Label(staleness, systemImage: model.trouble == .offline ? "wifi.slash" : "exclamationmark.circle")
                        .font(.saldimaNote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                if model.isWithoutSubaccounts, !model.filter.hasInside {
                    Text("Only what is in this account itself. Its sub-accounts are listed under Accounts.")
                        .font(.saldimaCaption)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                if model.isFiltered { Button("Reset the filter") { model.filter = .init() } }
                if !model.isFiltered, !model.balances.isEmpty, !model.days.isEmpty {
                    DisclosureGroup("Balances") {
                        ForEach(model.balances) { fact in LabeledContent(fact.label) { Text(fact.value).font(.saldimaRowAmount) } }
                    }
                }
                ForEach(model.isFiltered ? model.found ?? [] : model.days) { day in
                    Section(day.title) {
                        ForEach(day.rows) { row in
                            NavigationLink(value: Route.transaction(row.header(currency: activity.currency))) {
                                ActivityRowView(row: row)
                            }
                        }
                    }
                }
                if !model.isFiltered { end } else if model.hasMoreFound { Text("These are the newest. Type more, or set a filter, to see others.").font(.saldimaNote).foregroundStyle(.secondary) }
            }
            .refreshable { await model.refresh() }
            .overlay {
                if model.isFiltered {
                    if model.found?.isEmpty == true { ContentUnavailableView("Nothing found", systemImage: "magnifyingglass") } else if model.found == nil { ProgressView() }
                } else if model.days.isEmpty {
                    ContentUnavailableView("No transactions yet", systemImage: "tray")
                }
            }
        } else if let trouble = model.trouble {
            TroubleView(trouble: trouble) { await model.refresh() }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Asks for older ones when it comes into view.
    @ViewBuilder private var end: some View {
        if model.olderTrouble != nil {
            Button("Older transactions did not load. Try again.") {
                Task { await model.loadOlder() }
            }
        } else if let page = model.olderPage {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .id(page)
                .task(id: page) { await model.loadOlder() }
        }
    }
}

private struct ActivityFilterView: View {
    let app: AppModel
    @Bindable var model: ActivityModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("In order of", selection: $model.filter.order) { ForEach(ActivityModel.Filter.Order.allCases) { Text($0.title).tag($0) } }
                    Picker("Reconciled", selection: $model.filter.state) {
                        Text("All").tag(FindModel.State?.none)
                        ForEach(FindModel.State.allCases) { Text($0.title).tag(FindModel.State?.some($0)) }
                    }
                    if model.isWithoutSubaccounts { Toggle("Accounts inside", isOn: $model.filter.hasInside) }
                }
                Section {
                    day(say("From"), $model.filter.from)
                    day(say("To"), $model.filter.to)
                }
                if model.isFiltered { Section { Button("Reset the filter") { model.filter = .init() } } }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
    }

    @ViewBuilder private func day(_ title: String, _ date: Binding<Date?>) -> some View {
        Toggle(title, isOn: Binding(get: { date.wrappedValue != nil }, set: { date.wrappedValue = $0 ? model.today : nil }))
        if let value = date.wrappedValue {
            DatePicker(title, selection: Binding(get: { value }, set: { date.wrappedValue = $0 }), displayedComponents: .date).labelsHidden()
        }
    }
}

private struct ActivityRowView: View {
    let row: ActivityRow

    var body: some View {
        SaldimaRow(title: row.title, subtitle: row.detail) {
            if row.entry.hasReceipt {
                Image(systemName: "receipt").foregroundStyle(.tint)
            }
        } trailing: {
            Text(row.amount)
                .font(.saldimaAmount)
                .strikethrough(row.entry.voided)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}
