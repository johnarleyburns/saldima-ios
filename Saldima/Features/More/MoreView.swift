// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Every feature by its name.
struct MoreView: View {
    let app: AppModel
    let session: Session
    @State private var opened: Feature?

    var body: some View {
        NavigationStack {
            List {
                ForEach(Feature.groups) { group in
                    Section(group.title) {
                        ForEach(group.features) { FeatureRow(session: session, feature: $0, opened: $opened) }
                    }
                }
            }
            .opensRoutes(app: app, session: session)
            .opensFeature($opened, app: app, session: session)
            .navigationTitle("More")
        }
        .task(id: session.overview.overview?.book.id) {
            if session.overview.overview == nil { await session.overview.load() }
        }
    }
}

/// Goes to a page, opens a sheet or does it at once.
struct FeatureRow: View {
    let session: Session
    let feature: Feature
    @Binding var opened: Feature?

    var body: some View {
        switch feature {
        case .copy: CopyBookButton(session: session, symbol: feature.symbol)
        case .importStatements, .severalReports:
            Button { opened = feature } label: { NamedRow(title: feature.title, symbol: feature.symbol) }
        case .reports: NavigationLink(value: Route.reports) { label }
        case .taxReport: NavigationLink(value: Route.report(.taxReturn)) { label }
        case .accounts: NavigationLink(value: Route.allAccounts) { label }
        case .scheduled: NavigationLink(value: Route.plans) { label }
        case .budget: NavigationLink(value: Route.budget) { label }
        case .backup: NavigationLink(value: Route.backup) { label }
        case .invoices: NavigationLink(value: Route.invoices) { label }
        case .customers, .vendors, .employees, .jobs, .salesTaxes, .terms, .business, .importInvoices, .importEntries, .reconcile, .checks, .banks, .prices, .securities, .links, .bookOptions, .yearClosing,
             .file, .exportLists, .importLists, .assistant, .help, .tips, .loan, .depreciation, .check:
            NavigationLink(value: Route.feature(feature)) { label }
        }
    }

    private var label: some View { NamedRow(title: feature.title, symbol: feature.symbol) }
}

private struct FeatureSheets: ViewModifier {
    @Binding var opened: Feature?
    let app: AppModel
    let session: Session
    @State private var importing: ImportModel?
    @State private var page: SeveralReportsModel?

    func body(content: Content) -> some View {
        content
            .onChange(of: opened) { _, feature in
                guard let feature else { return }
                if feature == .importStatements { importing = session.importing() }
                if feature == .severalReports { page = session.several(nil) }
                opened = nil
            }
            .sheet(item: $importing) { ImportView(app: app, model: $0) }
            .sheet(item: $page) { SeveralReportsForm(app: app, model: $0) }
    }
}

extension View {
    /// For the features that are a sheet and not a page. Goes on the list with the rows.
    func opensFeature(_ opened: Binding<Feature?>, app: AppModel, session: Session) -> some View {
        modifier(FeatureSheets(opened: opened, app: app, session: session))
    }
}

/// The pages that only More and Find lead to by a value.
struct FeaturePage: View {
    let app: AppModel
    let session: Session
    let feature: Feature

    var body: some View {
        switch feature {
        case .banks: LinkedBanksView(app: app, bank: session.bank, talk: session.talk)
        case .prices: PricesView(app: app, model: session.prices, quotes: session.quotes)
        case .securities: SecuritiesView(app: app, model: session.securities)
        case .links: LinksView(app: app, session: session, model: session.links())
        case .bookOptions: BookRulesView(model: session.bookRules())
        case .yearClosing: YearClosingView(app: app, session: session)
        case .file: FileLinkView(link: app.link)
        case .exportLists: ListExportView(model: session.listExport())
        case .importLists: ListImportView(app: app, model: session.listImport())
        case .importEntries: ListImportView(app: app, model: session.listImport(.entries))
        case .assistant: AssistantView(model: app.assistant)
        case .check: CheckBookView(app: app, session: session)
        case .help: HelpView(help: session.help)
        case .tips: TipView(model: app.tips)
        case .loan: LoanCalculatorView(currency: session.overview.overview?.book.currency ?? "USD")
        case .depreciation: DepreciationView(app: app, session: session)
        case .reconcile, .checks: AccountForFeature(app: app, session: session, feature: feature)
        default: InvoicesView(app: app, model: session.business, opening: feature)
        }
    }
}

/// Reconciling and printing checks belong to one account, so it is asked for first.
private struct AccountForFeature: View {
    let app: AppModel
    let session: Session
    let feature: Feature
    @State private var reconciling: ReconcileModel?
    @State private var checks: CheckModel?

    var body: some View {
        let accounts = session.overview.accounts(for: feature)
        List(accounts) { account in
            Button {
                if feature == .checks { checks = session.checks(of: account.id) } else { reconciling = session.reconciling(account) }
            } label: {
                SaldimaRow(title: account.name, subtitle: account.path == account.name ? nil : account.path) { EmptyView() } trailing: { EmptyView() }
            }
            .buttonStyle(.plain)
        }
        .overlay {
            if accounts.isEmpty { ContentUnavailableView("No bank accounts yet", systemImage: "building.columns") }
        }
        .navigationTitle(feature.title)
        .navigationSubtitle("Choose an account")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $checks) { ChecksView(app: app, model: $0) }
        .sheet(item: $reconciling) { ReconcileView(app: app, session: session, model: $0) }
    }
}
