// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaPresentation

/// Decide what each bank transaction is.
struct ReviewView: View {
    let app: AppModel
    let session: Session
    @State private var picking: ReviewRow?
    @State private var asksToMatch = false
    @State private var asksToSend = false
    @State private var importing: ImportModel?

    private var model: ReviewModel { session.review }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Review")
                .navigationSubtitle(model.pending == 0 ? "" : "\(model.pending) from your bank")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Import statements", systemImage: "square.and.arrow.down") { importing = session.importing() }
                            .disabled(session.overview.overview == nil)
                    }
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
        .sheet(item: $importing) { ImportView(app: app, model: $0) }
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
                if model.hasBank { Section { BankRefreshRow(bank: session.bank) } }
                matches
                suggestions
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
                            : "Link your bank in Settings, or import a statement with the button above. Its transactions will wait for you here."))
                    .listRowBackground(Color.clear)
                }
            }
            .listSectionSpacing(.compact)
            .disabled(model.isMatchingAll || model.asking != nil)
            .refreshable { await model.load() }
            .announces(model.matchedAll)
            .announces(model.asked)
            .announces(model.askingProblem)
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

    /// The first refresh brings 90 days, and most of those are in the book already.
    @ViewBuilder private var matches: some View {
        if model.isMatchingAll {
            LabeledContent("Matching. \(model.pending) left to look at.") { ProgressView() }
        } else if model.matchable > 0 {
            Section {
                Text(model.hasMore
                    ? "Some of these look like they are in your book already."
                    : model.matchable == 1
                    ? "1 looks like it is in your book already."
                    : "\(model.matchable) look like they are in your book already.")
                Button("Match all", systemImage: "link") { asksToMatch = true }
                    .confirmationDialog("Match all of them?", isPresented: $asksToMatch, titleVisibility: .visible) {
                        Button("Match all") { Task { await model.matchAll() } }
                    } message: {
                        Text("Each one has the same account and amount as something in your book, at most 3 days apart. Matching ties the two together and adds nothing. A different purchase of the same amount would be tied too, so tap Not the same on any of those first.")
                    }
            }
        }
        if let done = model.matchedAll {
            Label(done, systemImage: "checkmark.circle").foregroundStyle(.secondary)
        }
    }

    /// Only for who has connected an assistant.
    @ViewBuilder private var suggestions: some View {
        if let asking = model.asking {
            LabeledContent(asking) { ProgressView() }
        } else if let assistant = app.assistant.assistant, let service = app.assistant.service, model.undecided > 0 {
            Button("Ask \(service.name) for categories", systemImage: "sparkles") {
                if app.assistant.isAllowed(.categories) { Task { await model.ask(assistant) } } else { asksToSend = true }
            }
            .confirmationDialog("Send this to \(service.company)?", isPresented: $asksToSend, titleVisibility: .visible) {
                Button("Send and ask") {
                    Task {
                        await app.assistant.allow(.categories)
                        await model.ask(assistant)
                    }
                }
            } message: {
                Text("It gets the names of the transactions that have no category, as your bank writes them, whether money came in or went out, and the names of your accounts. Names of people can be among them. Amounts, dates and balances are not sent, and long numbers are taken out. You are not asked again.")
            }
        }
        if let asked = model.asked { Label(asked, systemImage: "sparkles").foregroundStyle(.secondary) }
        if let problem = model.askingProblem {
            Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
        }
    }

    @ViewBuilder private var bottom: some View {
        VStack(spacing: Spacing.s) {
            if let skipped = model.lastSkipped {
                Button("Undo skip: \(skipped.description)", systemImage: "arrow.uturn.backward") {
                    Task { await model.undoSkip() }
                }
                .lineLimit(2)
                .buttonStyle(.glass)
            }
            if model.ready.count > 1, !model.isMatchingAll {
                Button {
                    Task { await model.confirmReady() }
                } label: {
                    Text("Confirm \(model.ready.count) with a category").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.saldimaOnAccent)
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
            if let note = row.note {
                Label(note, systemImage: row.isDoubtful ? "questionmark.circle" : "sparkles")
                    .font(.callout)
                    .foregroundStyle(row.isDoubtful ? AnyShapeStyle(Color.saldimaWarning) : AnyShapeStyle(.secondary))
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
                .accessibilityLabel("\(row.title) is not the same")
        case .category(let name):
            Button(name, action: pick)
                .accessibilityHint("Changes the category")
        case .undecided:
            Button("Choose category", action: pick).tint(.secondary)
                .accessibilityLabel("Choose a category for \(row.title)")
        }
    }

    @ViewBuilder private var decision: some View {
        switch row.choice {
        case .match:
            Button("Match", systemImage: "link") { Task { await model.match(row.id) } }
                .accessibilityLabel("Match \(row.title)")
                .mainButton()
        case .category:
            Button("Confirm", systemImage: "checkmark") { Task { await model.confirm(row.id) } }
                .accessibilityLabel("Confirm \(row.title)")
                .mainButton()
        case .undecided:
            Button("Skip") { Task { await model.skip(row.id) } }.tint(.secondary)
                .accessibilityLabel("Skip \(row.title)")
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
                            .accessibilityLabel("Restore \(row.title)")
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
