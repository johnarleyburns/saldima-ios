// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Picks one account out of a grouped, searchable list.
struct CategoryPicker: View {
    let app: AppModel
    let title: LocalizedStringKey
    var subtitle = ""
    /// The list for what was typed.
    let list: (String) -> CategoryList
    let choose: (Guid) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let list = list(search)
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
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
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
