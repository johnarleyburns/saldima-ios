// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

struct CategoryPicker: View {
    let app: AppModel
    let row: ReviewRow
    let accounts: [Overview.Account]
    let choose: (Guid) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let list = CategoryList(accounts, for: row.item, search: search)
        NavigationStack {
            List(list.sections) { section in
                Section(section.title) {
                    ForEach(section.rows) { account in
                        Button {
                            choose(account.id)
                            dismiss()
                        } label: {
                            SaldimaRow(title: account.name, subtitle: account.place) {
                                EmptyView()
                            } trailing: {
                                EmptyView()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .overlay {
                if list.sections.isEmpty { ContentUnavailableView.search(text: search) }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Choose category")
            .navigationSubtitle("\(row.title) \u{B7} \(row.amount)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .coveredWhenAway(app)
    }
}
