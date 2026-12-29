// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// How current everything is, for the book and for each bank account.
struct UpdateStatusView: View {
    let app: AppModel
    let model: OverviewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.dates) { fact in
                        // One above the other: a date never fights its label for room.
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(fact.label).font(.saldimaCaption).foregroundStyle(.secondary)
                            Text(fact.value)
                            if let detail = fact.detail {
                                Text(detail).font(.saldimaCaption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Last backup").font(.saldimaCaption).foregroundStyle(.secondary)
                        Text(app.backup.last)
                    }
                    .accessibilityElement(children: .combine)
                }
                if !model.accountDates.isEmpty {
                    Section("By account") {
                        ForEach(model.accountDates) { account in
                            SaldimaRow(title: account.name, subtitle: account.line) {
                                EmptyView()
                            } trailing: {
                                EmptyView()
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle("Update status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .coveredWhenAway(app)
    }
}
