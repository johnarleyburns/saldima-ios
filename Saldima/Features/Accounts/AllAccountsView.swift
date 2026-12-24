// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Every account, as a tree that opens and closes.
struct AllAccountsView: View {
    @Bindable var model: OverviewModel

    var body: some View {
        List {
            ForEach(model.tree.rows) { row in
                AccountRowView(row: row) { withAnimation { model.turn(row.id) } }
            }
        }
        .navigationTitle("All accounts")
        .navigationSubtitle(model.bookName ?? "")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("View options", systemImage: "ellipsis") {
                    Button("Expand all", systemImage: "chevron.down") { withAnimation { model.openAll() } }
                    Button("Collapse all", systemImage: "chevron.right") { withAnimation { model.closeAll() } }
                    if model.tree.leavesSomeOut {
                        Toggle("Show hidden and unused", isOn: $model.showsAll)
                    }
                }
            }
        }
        .refreshable { await model.refresh() }
    }
}

private struct AccountRowView: View {
    let row: AccountRow
    let turn: () -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            chevron
            if row.isGroup, row.branch != .none {
                // Nothing to see in it, so all of it opens and closes.
                Button(action: turn) { label }
                    .buttonStyle(.plain)
                    .accessibilityValue(row.branch == .open ? "Expanded" : "Collapsed")
            } else {
                NavigationLink(value: row.id) { label }
            }
        }
        .padding(.leading, CGFloat(row.depth) * Spacing.l)
    }

    private var label: some View {
        SaldimaRow(
            title: row.name, titleFont: row.depth == 0 ? .saldimaTitle : .saldimaBody, subtitle: row.note
        ) {
            EmptyView()
        } trailing: {
            Text(row.amount).font(.saldimaAmount)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }

    /// Keeps its width without a branch, so that names line up.
    private var chevron: some View {
        Button(action: turn) {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(row.branch == .open ? 90 : 0))
                .frame(width: 28, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .opacity(row.branch == .none ? 0 : 1)
        .disabled(row.branch == .none)
        .accessibilityHidden(row.branch == .none || row.isGroup)
        .accessibilityLabel(row.branch == .open ? "Collapse \(row.name)" : "Expand \(row.name)")
    }
}
