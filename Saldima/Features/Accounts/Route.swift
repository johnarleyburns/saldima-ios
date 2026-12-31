// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Every screen that can lie on top of a tab's first one.
///
/// All links go through this. A link that brings its own view does not mix with
/// ones that bring a value: the new screen appears and is gone again at once.
enum Route: Hashable {
    case allAccounts
    case account(Guid)
    case transaction(TransactionHeader)
    case statement(StatementModel.Kind)
    case reports
    case report(ReportName)
    case savedReport(SavedReport)
    /// One of a file: which file, and which report in it.
    case fileReport(Guid, String)
    /// The report of one account.
    case register(Guid)
    case backup
    case invoices
    case plans
    case budget
    /// Something that only More and Find lead to.
    case feature(Feature)
    case helpPage(String)
}

extension View {
    /// Goes on the first screen of a stack, never on one that is pushed.
    func opensRoutes(app: AppModel, session: Session) -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .allAccounts:
                AllAccountsView(app: app, session: session, model: session.overview)
            case .account(let id):
                if let account = session.overview.account(id) {
                    ActivityView(app: app, session: session, account: account)
                } else {
                    GoneAccountView()
                }
            case .transaction(let header):
                TransactionView(app: app, session: session, model: session.transaction(header))
            case .statement(let kind):
                StatementView(session: session, kind: kind)
            case .reports:
                ReportsView(app: app, session: session, model: session.savedReports)
            case .report(let report):
                ReportView(app: app, session: session, report: report)
            case .fileReport(let id, let report):
                if let file = session.reportFiles.files.first(where: { $0.id == id }), let one = file.reports.first(where: { $0.id == report }) {
                    FileReportView(app: app, session: session, model: session.report(one, in: file))
                }
            case .savedReport(let saved):
                if saved.report == .several {
                    SeveralReportsView(app: app, session: session, page: saved)
                } else {
                    ReportView(app: app, session: session, saved: saved)
                }
            case .register(let account):
                ReportView(app: app, session: session, report: .register, account: account)
            case .backup:
                BackupView(backup: app.backup)
            case .invoices:
                InvoicesView(app: app, model: session.business)
            case .plans:
                PlansView(app: app, session: session)
            case .budget:
                BudgetView(app: app, session: session)
            case .feature(let feature):
                FeaturePage(app: app, session: session, feature: feature)
            case .helpPage(let id):
                if let page = session.help.page(id) { HelpPageView(app: app, session: session, page: page) }
            }
        }
    }
}

/// Where an account was that has been deleted. There is nothing to see, so it goes back.
private struct GoneAccountView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ContentUnavailableView("This account is no longer in your book", systemImage: "tray").task { dismiss() }
    }
}
