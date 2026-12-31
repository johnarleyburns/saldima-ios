// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// The lines of a report, for a section of a list.
struct ReportTable: View {
    let model: ReportModel
    let overview: OverviewModel
    /// Only the lines with these words in them.
    var words = ""
    /// From a table, in which a line cannot be a link by itself.
    @Binding var opened: Route?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // With very large letters there is no room for a table.
        if model.isSideBySide, !typeSize.isAccessibilitySize {
            ReportGrid(columns: model.columns, rows: model.rows(with: words)) { row in
                if let transaction = row.transaction { return { opened = .transaction(transaction) } }
                return row.account.flatMap { overview.account($0) }.map { account in { opened = .account(account.id) } }
            }
        } else {
            ForEach(model.rows(with: words)) { row($0) }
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

extension View {
    /// What was touched in a table.
    func opens(_ route: Binding<Route?>, app: AppModel, session: Session?) -> some View {
        navigationDestination(item: route) { route in
            if let session {
                switch route {
                case .account(let id): if let account = session.overview.account(id) { ActivityView(app: app, session: session, account: account) }
                case .transaction(let header): TransactionView(app: app, session: session, model: session.transaction(header))
                default: EmptyView()
                }
            }
        }
    }
}
