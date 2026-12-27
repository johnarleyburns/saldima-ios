// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Picks one account out of a grouped, searchable list.
struct CategoryPicker: View {
    let app: AppModel
    let title: String
    var subtitle = ""
    /// The list for what was typed.
    let list: (String) -> CategoryList
    let choose: (Guid) -> Void
    /// For money that is for several invoices or bills at once.
    var several: () -> SeveralModel? = { nil }
    /// Made once, so that it keeps what was ticked.
    @State private var checklist: SeveralModel?
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let list = list(search)
        NavigationStack {
            List {
                if let checklist, search.isEmpty {
                    NavigationLink(checklist.kind == .invoice ? say("Several invoices") : say("Several bills")) {
                        SeveralView(model: checklist) { dismiss() }
                    }
                }
                ForEach(list.sections) { section in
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
            }
            .overlay {
                if list.sections.isEmpty { ContentUnavailableView.search(text: search) }
            }
            .onAppear { if checklist == nil { checklist = several() } }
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

/// Ticks the invoices or bills that one transaction paid.
private struct SeveralView: View {
    @Bindable var model: SeveralModel
    let close: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(model.rows) { row in
                    Button { model.toggle(row.id) } label: {
                        SaldimaRow(title: row.title, subtitle: row.detail) {
                            Image(systemName: row.isChosen ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(row.isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                .accessibilityHidden(true)
                        } trailing: {
                            Text(row.amount).font(.saldimaAmount)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(row.isChosen ? .isSelected : [])
                }
            } footer: {
                Text(model.status)
            }
            if let rest = model.rest {
                Section { Toggle(say("Keep \(rest) for the next one"), isOn: $model.keepsRest) }
            }
        }
        .navigationTitle(model.kind == .invoice ? say("Several invoices") : say("Several bills"))
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.status)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    model.finish()
                    close()
                }
                .disabled(!model.canFinish)
            }
        }
    }
}
