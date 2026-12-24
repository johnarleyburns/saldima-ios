// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaPresentation

/// Decide what each bank transaction is.
struct ReviewView: View {
    let app: AppModel
    let session: Session
    @State private var picking: ReviewRow?

    private var model: ReviewModel { session.review }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Review")
                .navigationSubtitle(model.pending == 0 ? "" : "\(model.pending) from your bank")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { SkippedView(model: model) } label: {
                            Label("Skipped", systemImage: "tray.full")
                        }
                    }
                }
        }
        // Again for another book, and once the first one is known.
        .task(id: session.overview.overview?.book.id) {
            if session.overview.overview == nil { await session.overview.load() }
            await model.load()
        }
        .alert("Not recorded", isPresented: Binding(
            get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .sheet(item: $picking) { row in
            CategoryPicker(app: app, title: "Choose category", subtitle: "\(row.title) \u{B7} \(row.amount)") {
                CategoryList(session.overview.overview?.accounts ?? [], for: row.item, search: $0)
            } choose: {
                model.choose($0, for: row.id)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if model.isKnown {
            List {
                Section { BankRefreshRow(bank: session.bank) }
                if model.trouble != nil {
                    Label("Could not update. Pull down to try again.", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(model.rows) { row in
                    Section { ReviewCard(row: row, model: model) { picking = row } }
                }
                if model.hasMore {
                    ProgressView().frame(maxWidth: .infinity).task { await model.loadMore() }
                        .id(model.rows.count)
                }
                if model.rows.isEmpty, !model.hasMore {
                    ContentUnavailableView(
                        "Nothing to review", systemImage: "checkmark.circle",
                        description: Text(model.hasBank
                            ? "New bank transactions will wait for you here."
                            : "Link a bank on saldima.com, and its transactions will wait for you here."))
                    .listRowBackground(Color.clear)
                }
            }
            .listSectionSpacing(.compact)
            .refreshable { await model.load() }
            .safeAreaInset(edge: .bottom) { bottom }
        } else if let trouble = model.trouble ?? session.overview.trouble {
            TroubleView(trouble: trouble) {
                await session.overview.refresh()
                await model.load()
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var bottom: some View {
        VStack(spacing: Spacing.s) {
            if let skipped = model.lastSkipped {
                Button("Undo skip: \(skipped.description)", systemImage: "arrow.uturn.backward") {
                    Task { await model.undoSkip() }
                }
                .lineLimit(1)
                .buttonStyle(.glass)
            }
            if model.ready.count > 1 {
                Button {
                    Task { await model.confirmReady() }
                } label: {
                    Text("Confirm \(model.ready.count) with a category").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, Spacing.s)
    }
}

private struct ReviewCard: View {
    let row: ReviewRow
    let model: ReviewModel
    let pick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            SaldimaRow(title: row.title, titleFont: .saldimaTitle, subtitle: row.detail) {
                EmptyView()
            } trailing: {
                Text(row.amount).font(.saldimaAmount)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.spoken)
            if case .match(let words) = row.choice {
                Label(words, systemImage: "link").font(.callout).foregroundStyle(.secondary)
            }
            // Side by side while they fit.
            ViewThatFits(in: .horizontal) {
                HStack { choice; Spacer(); decision }
                VStack(alignment: .leading, spacing: Spacing.m) { choice; decision }
            }
        }
        .padding(.vertical, Spacing.xs)
        // Or the whole card is one button.
        .buttonStyle(.bordered)
        .swipeActions {
            Button("Skip", systemImage: "tray.and.arrow.down") { Task { await model.skip(row.id) } }
        }
        .contextMenu {
            Button("Skip", systemImage: "tray.and.arrow.down") { Task { await model.skip(row.id) } }
        }
    }

    @ViewBuilder private var choice: some View {
        switch row.choice {
        case .match:
            Button("Not the same") { model.isNotTheSame(row.id) }.tint(.secondary)
        case .category(let name):
            Button(name, action: pick)
                .accessibilityHint("Changes the category")
        case .undecided:
            Button("Choose category", action: pick).tint(.secondary)
        }
    }

    @ViewBuilder private var decision: some View {
        switch row.choice {
        case .match:
            Button("Match", systemImage: "link") { Task { await model.match(row.id) } }
                .buttonStyle(.borderedProminent)
        case .category:
            Button("Confirm", systemImage: "checkmark") { Task { await model.confirm(row.id) } }
                .buttonStyle(.borderedProminent)
        case .undecided:
            Button("Skip") { Task { await model.skip(row.id) } }.tint(.secondary)
        }
    }
}

/// What was skipped, to bring back.
private struct SkippedView: View {
    let model: ReviewModel

    var body: some View {
        List {
            ForEach(model.skippedRows) { row in
                SaldimaRow(title: row.title, subtitle: row.detail) {
                    EmptyView()
                } trailing: {
                    VStack(alignment: .trailing, spacing: Spacing.xs) {
                        Text(row.amount).font(.saldimaAmount)
                        Button("Restore") { Task { await model.restore(row.id) } }
                            .buttonStyle(.borderless)
                    }
                }
            }
            if model.hasMoreSkipped {
                ProgressView().frame(maxWidth: .infinity).task { await model.loadMoreSkipped() }
                    .id(model.skippedRows.count)
            }
        }
        .overlay {
            if model.isSkippedKnown, model.skippedRows.isEmpty {
                ContentUnavailableView("Nothing skipped", systemImage: "tray")
            } else if !model.isSkippedKnown {
                if let trouble = model.trouble {
                    TroubleView(trouble: trouble) { await model.loadSkipped() }
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Skipped")
        .task { await model.loadSkipped() }
    }
}
