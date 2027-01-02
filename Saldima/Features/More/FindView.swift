// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Finds what the app can do, accounts, reports, and entries in the whole book.
struct FindView: View {
    let app: AppModel
    let session: Session
    @State private var opened: Feature?
    @State private var showsFilter = false
    @State private var document: BusinessModel.Found?
    @State private var partner: BusinessModel.Found?

    var body: some View {
        @Bindable var model = session.find
        NavigationStack {
            List {
                if model.isFiltered {
                    Section {
                        Button("Reset the filter") { model.filter = .init() }
                    }
                }
                AskSection(app: app, session: session, words: model.question.isEmpty || model.isFiltered ? "" : model.words)
                if !model.features.isEmpty {
                    Section("In Saldima") {
                        ForEach(model.features) { FeatureRow(session: session, feature: $0, opened: $opened) }
                    }
                }
                if !model.helpPages.isEmpty {
                    Section("Help") {
                        ForEach(model.helpPages) { HelpRow(page: $0) }
                    }
                }
                if !model.foundAccounts.isEmpty {
                    Section("Accounts") {
                        ForEach(model.foundAccounts) { account in
                            NavigationLink(value: Route.account(account.id)) {
                                SaldimaRow(title: account.name, subtitle: account.path == account.name ? nil : account.path) { EmptyView() } trailing: { EmptyView() }
                            }
                        }
                    }
                }
                if !model.foundPartners.isEmpty { Section("Customers and vendors") { ForEach(model.foundPartners) { found in row(found) { partner = found } } } }
                if !model.foundDocuments.isEmpty { Section("Invoices and bills") { ForEach(model.foundDocuments) { found in row(found) { document = found } } } }
                if !model.reports.isEmpty || !model.savedReports.isEmpty {
                    Section("Reports") {
                        ForEach(model.savedReports) { saved in NavigationLink(saved.name, value: Route.savedReport(saved)) }
                        ForEach(model.reports) { report in NavigationLink(ReportModel.title(of: report), value: Route.report(report)) }
                    }
                }
                if !model.rows.isEmpty {
                    Section {
                        ForEach(model.rows) { row in
                            NavigationLink(value: Route.transaction(row.header)) {
                                SaldimaRow(title: row.header.title, subtitle: row.detail) { EmptyView() } trailing: {
                                    Text(row.header.amount).font(.saldimaAmount).strikethrough(row.header.isVoided)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    } header: {
                        Text("Entries")
                    } footer: {
                        if model.hasMore { Text("These are the newest. Type more, or set a filter, to see others.") }
                    }
                }
                if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.find() } }
            }
            .overlay {
                if model.foundNothing, app.assistant.assistant == nil {
                    ContentUnavailableView.search(text: model.words)
                } else if model.question.isEmpty {
                    ContentUnavailableView {
                        Label("Find", systemImage: "magnifyingglass")
                    } description: {
                        Text("A name, a number, a memo or an amount from your whole book. An account, a report, or how something is done.")
                    } actions: {
                        NavigationLink(Feature.help.title, value: Route.feature(.help))
                    }
                } else if model.isLooking, model.rows.isEmpty, model.features.isEmpty, model.helpPages.isEmpty {
                    ProgressView()
                }
            }
            .opensRoutes(app: app, session: session)
            .opensFeature($opened, app: app, session: session)
            .navigationTitle("Find")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Filter", systemImage: model.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") { showsFilter = true }
                }
            }
            .searchable(text: $model.words)
            .autocorrectionDisabled()
        }
        .task(id: model.question) {
            // Not for every letter.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await model.find()
        }
        .task(id: session.overview.overview?.book.id) {
            if session.overview.overview == nil { await session.overview.load() }
            await session.savedReports.load()
            if !session.business.isKnown { await session.business.load() }
        }
        .sheet(item: $document) { DocumentView(app: app, model: session.business, id: $0.id) }
        .sheet(item: $partner) { PartnerSheet(app: app, model: session.business, id: $0.id) }
        .sheet(isPresented: $showsFilter) { FilterView(app: app, model: model) }
    }

    private func row(_ found: BusinessModel.Found, _ open: @escaping () -> Void) -> some View {
        Button {
            session.business.kind = found.kind
            open()
        } label: {
            SaldimaRow(title: found.title, subtitle: found.subtitle) { EmptyView() } trailing: { Text(found.amount).font(.saldimaAmount) }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// From and to, how much, and whether it is reconciled. For Find, and for the page of an account.
struct FilterFields: View {
    @Binding var filter: FindModel.Filter
    let today: Date

    var body: some View {
        Section {
            Picker("Reconciled", selection: $filter.state) {
                Text("All").tag(FindModel.State?.none)
                ForEach(FindModel.State.allCases) { Text($0.title).tag(FindModel.State?.some($0)) }
            }
        }
        Section {
            day(say("From"), $filter.from)
            day(say("To"), $filter.to)
        }
        Section("Amount") {
            TextField("At least", text: $filter.least).keyboardType(.decimalPad)
            TextField("At most", text: $filter.most).keyboardType(.decimalPad)
        }
    }

    @ViewBuilder private func day(_ title: String, _ date: Binding<Date?>) -> some View {
        Toggle(title, isOn: Binding(get: { date.wrappedValue != nil }, set: { date.wrappedValue = $0 ? today : nil }))
        if let chosen = date.wrappedValue {
            DatePicker(title, selection: Binding(get: { chosen }, set: { date.wrappedValue = $0 }), displayedComponents: .date).labelsHidden()
        }
    }
}

private struct FilterView: View {
    let app: AppModel
    @Bindable var model: FindModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Account", selection: $model.filter.account) {
                        Text("All").tag(Guid?.none)
                        ForEach(model.accounts) { Text($0.path).tag(Guid?.some($0.id)) }
                    }
                    .pickerStyle(.navigationLink)
                }
                FilterFields(filter: $model.filter, today: model.today)
                if model.isFiltered { Section { Button("Reset the filter") { model.filter = .init() } } }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
    }
}
