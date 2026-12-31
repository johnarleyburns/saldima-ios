// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Entries, invoices and bills with a link, and what it leads to.
struct LinksView: View {
    private struct Shown: Identifiable {
        let id: Guid
    }

    let app: AppModel
    let session: Session
    @State var model: LinksModel
    @State private var shown: Shown?

    var body: some View {
        List {
            if !model.entries.isEmpty {
                Section("Entries") {
                    ForEach(model.entries) { row in
                        NavigationLink(value: Route.transaction(row.owner)) { line(row.title, row.link) }.contextMenu { open(row.page) }
                    }
                }
            }
            if !model.documents.isEmpty {
                Section("Invoices and bills") {
                    ForEach(model.documents) { row in
                        Button { shown = Shown(id: row.owner) } label: { line(row.title, row.link) }.buttonStyle(.plain).contextMenu { open(row.page) }
                    }
                }
            }
        }
        .overlay {
            if model.isKnown, model.isEmpty {
                ContentUnavailableView(
                    "Nothing is linked yet", systemImage: "link",
                    description: Text("Open an entry, an invoice or a bill, and choose \u{201C}Link to a web page\u{201D} in its menu."))
            } else if !model.isKnown, let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            }
        }
        .navigationTitle(Feature.links.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
        .sheet(item: $shown) { DocumentView(app: app, model: session.business, id: $0.id) }
    }

    private func line(_ title: String, _ link: String) -> some View {
        SaldimaRow(title: title, subtitle: link) { EmptyView() } trailing: { EmptyView() }
    }

    @ViewBuilder private func open(_ page: URL?) -> some View {
        if let page { Link(destination: page) { Label("Open the page", systemImage: "safari") } }
    }
}
