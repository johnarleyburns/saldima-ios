// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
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
                if model.isWithoutSubaccounts {
                    Text("Only what is in this account itself. Its sub-accounts are listed under Accounts.")
                        .font(.saldimaCaption)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                if !model.balances.isEmpty, !model.days.isEmpty {
                    DisclosureGroup("Balances") {
                        ForEach(model.balances) { fact in LabeledContent(fact.label) { Text(fact.value).font(.saldimaRowAmount) } }
                    }
                }
                ForEach(model.days) { day in
                    Section(day.title) {
                        ForEach(day.rows) { row in
                            NavigationLink(value: Route.transaction(row.header(currency: activity.currency))) {
                                ActivityRowView(row: row)
                            }
                        }
                    }
                }
                end
            }
            .refreshable { await model.refresh() }
            .overlay {
                if model.days.isEmpty {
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
