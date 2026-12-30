// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Every transaction with a photo, by month.
struct ReceiptsView: View {
    let app: AppModel
    let session: Session
    @State private var adding: NewReceiptModel?
    @State private var source: PhotoSource?

    private var model: ReceiptsModel { session.receipts }

    var body: some View {
        NavigationStack {
            content
                .opensRoutes(app: app, session: session)
                .navigationTitle("Receipts")
                .takesReceiptPhoto(from: $source) { photo, lines in
                    Task { adding = await model.start(photo, lines: lines) }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        if let unfinished = model.unfinished {
                            // One at a time: a new one would write over it.
                            Button("Continue the receipt", systemImage: "plus") { adding = unfinished }
                        } else {
                            ReceiptPhotoMenu(source: $source) {
                                Label("Add a receipt", systemImage: "plus")
                            }
                            .disabled(session.overview.overview == nil)
                        }
                    }
                }
        }
        // Again for another book, and once the first one is known.
        .task(id: session.overview.overview?.book.id) {
            if session.overview.overview == nil { await session.overview.load() }
            await model.load()
        }
        .sheet(item: $adding) { NewReceiptView(app: app, session: session, model: $0) }
    }

    @ViewBuilder private var content: some View {
        if model.isKnown || model.unfinished != nil {
            List {
                if let unfinished = model.unfinished {
                    Section("Not saved yet") {
                        Button { adding = unfinished } label: {
                            Label(unfinished.shop.isEmpty ? say("Receipt") : unfinished.shop, systemImage: "pencil")
                        }
                        .swipeActions {
                            Button("Discard", role: .destructive) { Task { await model.discardUnfinished() } }
                        }
                        .contextMenu {
                            Button("Discard", systemImage: "trash", role: .destructive) { Task { await model.discardUnfinished() } }
                        }
                    }
                }
                if model.trouble != nil {
                    Label("Could not update. Pull down to try again.", systemImage: "exclamationmark.circle")
                        .font(.saldimaNote).foregroundStyle(.secondary)
                }
                ForEach(model.months) { month in
                    Section(month.title) {
                        ForEach(month.rows) { row in
                            NavigationLink(value: Route.transaction(row.header)) {
                                SaldimaRow(title: row.header.title, subtitle: row.detail) {
                                    Image(systemName: "receipt").foregroundStyle(.tint)
                                } trailing: {
                                    Text(row.header.amount).font(.saldimaAmount)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                if model.isCut {
                    Text("Only the newest receipts are listed. Older ones are in their accounts.").font(.saldimaNote).foregroundStyle(.secondary)
                }
            }
            .refreshable { await model.load() }
            .overlay {
                if model.isKnown, model.months.isEmpty, model.unfinished == nil {
                    ContentUnavailableView(
                        "No receipts yet", systemImage: "receipt",
                        description: Text("Tap + to photograph one. Saldima reads the total, day and shop for you."))
                }
            }
        } else if let trouble = model.trouble ?? session.overview.trouble {
            TroubleView(trouble: trouble) {
                await session.overview.refresh()
                await model.load()
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
