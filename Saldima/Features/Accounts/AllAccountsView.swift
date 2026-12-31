// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Every account. Groups open and close, and nothing is indented: names need the room.
struct AllAccountsView: View {
    let app: AppModel
    let session: Session
    @Bindable var model: OverviewModel
    @State private var form: AccountFormModel?
    @State private var starting: StartingAccountsModel?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var motion: Animation? { reducesMotion ? nil : .default }

    var body: some View {
        List {
            ForEach(model.tree.rows) { row in
                AccountRowView(row: row) { withAnimation(motion) { model.turn(row.id) } }
                    .contextMenu {
                        if let account = model.account(row.id) {
                            Button("Edit account", systemImage: "pencil") { form = session.form(for: account) }
                            Button("New account inside", systemImage: "plus") { form = session.newAccount(in: account) }
                        }
                    }
            }
        }
        .navigationTitle("All accounts")
        .navigationSubtitle(model.bookName ?? "")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New account", systemImage: "plus") { form = session.newAccount() }
            }
        }
        .sheet(item: $form) { form in
            AccountFormView(app: app, model: form) { made in
                // One that nothing happened in yet is left out otherwise.
                if let made, !model.tree.shows(made, among: model.overview?.accounts ?? []) { model.showsAll = true }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("View options", systemImage: "ellipsis") {
                    Button("Expand all", systemImage: "chevron.down") { withAnimation(motion) { model.openAll() } }
                    Button("Collapse all", systemImage: "chevron.right") { withAnimation(motion) { model.closeAll() } }
                    Button("Add starting accounts\u{2026}", systemImage: "text.badge.plus") { starting = session.startingAccounts() }
                    if model.tree.leavesSomeOut {
                        Toggle("Show hidden and unused", isOn: $model.showsAll)
                    }
                }
            }
        }
        .refreshable { await model.refresh() }
        .sheet(item: $starting) { StartingAccountsView(app: app, model: $0) }
    }
}

/// One account in a list that opens and closes.
struct AccountRowView: View {
    let row: AccountRow
    let turn: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            chevron
            if row.isGroup, row.branch != .none {
                // Nothing to see in it, so all of it opens and closes.
                Button(action: turn) { label }
                    .buttonStyle(.plain)
                    .accessibilityValue(row.branch == .open ? say("Expanded") : say("Collapsed"))
            } else {
                NavigationLink(value: Route.account(row.id)) { label }
                    .navigationLinkIndicatorVisibility(.hidden)
            }
        }
        // At the edge, where it takes no room from the name.
        .overlay(alignment: .leading) {
            if let color = row.color { Capsule().fill(Color(color)).frame(width: 4).padding(.vertical, Spacing.xs).accessibilityHidden(true) }
        }
        .listRowInsets(.leading, 0)
        .listRowInsets(.vertical, 0)
    }

    private var label: some View {
        SaldimaRow(
            title: row.name, titleFont: .saldimaRowTitle.weight(weight), subtitle: row.note
        ) {
            EmptyView()
        } trailing: {
            Text(row.amount).font(.saldimaRowAmount).fixedSize()
        }
        // As high as a finger, not only as its letters.
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }

    /// Main groups, groups inside them, accounts.
    private var weight: Font.Weight { row.depth == 0 ? .bold : row.branch == .none ? .regular : .semibold }

    @Environment(\.layoutDirection) private var direction

    /// Keeps its width without a branch, so that names line up.
    private var chevron: some View {
        Button(action: turn) {
            Image(systemName: "chevron.right")
                .font(.saldimaSmall.weight(.semibold))
                .foregroundStyle(.secondary)
                // Down in either case: the arrow itself points left in Arabic and Hebrew.
                .rotationEffect(.degrees(row.branch == .open ? (direction == .rightToLeft ? -90 : 90) : 0))
                // As large as a finger, whatever the arrow is, but it takes less room than that from the names.
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .padding(.horizontal, -Spacing.xs)
        }
        .buttonStyle(.borderless)
        .opacity(row.branch == .none ? 0 : 1)
        .disabled(row.branch == .none)
        .accessibilityHidden(row.branch == .none || row.isGroup)
        .accessibilityLabel(row.branch == .open ? say("Collapse \(row.name)") : say("Expand \(row.name)"))
    }
}
