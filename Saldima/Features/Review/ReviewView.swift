// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Decide what each bank transaction is.
struct ReviewView: View {
    let app: AppModel
    let session: Session
    @State private var picking: ReviewRow?
    @State private var asksToMatch = false
    @State private var statements: StatementsModel

    init(app: AppModel, session: Session) {
        self.app = app
        self.session = session
        _statements = State(initialValue: session.statements())
    }
    @State private var importing: ImportModel?
    @Environment(\.dynamicTypeSize) private var size

    private var model: ReviewModel { session.review }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Review")
                .navigationSubtitle(model.pending == 0 ? "" : say("\(count: model.pending) from your bank"))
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
            await statements.load()
        }
        .onChange(of: importing == nil) { _, isClosed in if isClosed { Task { await statements.load() } } }
        .alert("Not recorded", isPresented: Binding(
            get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .sheet(item: $importing) { ImportView(app: app, model: $0) }
        .sheet(item: $picking) { row in
            CategoryPicker(app: app, title: say("Choose category"), subtitle: "\(row.title) \u{B7} \(row.amount)") {
                model.choices(for: row, search: $0)
            } choose: {
                model.choose($0, for: row.id)
            } several: { model.several(for: row) }
        }
    }

    @ViewBuilder private var content: some View {
        if model.isKnown {
            List {
                if model.hasBank { Section { BankRefreshRow(bank: session.bank) } }
                PlansDue(model: session.plans)
                if statements.total > 0 {
                    Section {
                        NavigationLink {
                            StatementsView(app: app, session: session, model: statements)
                        } label: {
                            LabeledContent("Statements", value: say("\(count: statements.reconciled) of \(count: statements.total) reconciled"))
                        }
                    }
                }
                matches
                AskAssistant(app: app, model: model)
                if model.trouble != nil {
                    Label("Could not update. Pull down to try again.", systemImage: "exclamationmark.circle")
                        .font(.saldimaNote).foregroundStyle(.secondary)
                }
                ForEach(model.rows) { row in
                    Section { ReviewCard(row: row, model: model) { picking = row } }
                }
                if model.hasMore {
                    ProgressView().frame(maxWidth: .infinity).task { await model.loadMore() }
                        .id(model.rows.count)
                }
                if model.rows.isEmpty, !model.hasMore, session.plans.due.isEmpty {
                    ContentUnavailableView(
                        "Nothing to review", systemImage: "checkmark.circle",
                        description: Text(model.hasBank
                            ? say("New bank transactions will wait for you here.")
                            : say("Link your bank in Settings, or import a statement with the button above. Its transactions will wait for you here.")))
                    .listRowBackground(Color.clear)
                }
            }
            .listSectionSpacing(.compact)
            .disabled(model.isMatchingAll || model.asking != nil)
            .refreshable {
                await model.load()
                await session.plans.load()
            }
            .announces(model.matchedAll)
            .announces(model.asked)
            .announces(model.askingProblem)
            .safeAreaBar(edge: .bottom) { bottom }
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
            LabeledContent(say("Matching. \(count: model.pending) left to look at.")) { ProgressView() }
        } else if model.matchable > 0 {
            Section {
                Text(model.hasMore
                    ? say("Some of these look like they are in your book already.")
                    : model.matchable == 1
                    ? say("1 looks like it is in your book already.")
                    : say("\(count: model.matchable) look like they are in your book already."))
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

    @ViewBuilder private var bottom: some View {
        VStack(spacing: Spacing.s) {
            if let skipped = model.lastSkipped {
                Button(say("Undo skip: \(skipped.description)"), systemImage: "arrow.uturn.backward") {
                    Task { await model.undoSkip() }
                }
                .lineLimit(size.isAccessibilitySize ? nil : 2)
                .buttonStyle(.glass)
            }
            if model.ready.count > 1, !model.isMatchingAll {
                Button {
                    Task { await model.confirmReady() }
                } label: {
                    Text(say("Confirm \(count: model.ready.count) with a category")).frame(maxWidth: .infinity)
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

struct ReviewCard: View {
    let row: ReviewRow
    let model: ReviewModel
    let pick: () -> Void
    @State private var seeks = false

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
                Label(words, systemImage: "link").font(.saldimaNote).foregroundStyle(.secondary)
            }
            if case .payment(let words) = row.choice {
                Label(words, systemImage: "doc.text").font(.saldimaNote).foregroundStyle(.secondary)
            }
            if let note = row.note {
                Label(note, systemImage: row.isDoubtful ? "questionmark.circle" : "sparkles")
                    .font(.saldimaNote)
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
            Button("Find it in the book\u{2026}", systemImage: "magnifyingglass") { seeks = true }
            Button("Skip", systemImage: "tray.and.arrow.down") { Task { await model.skip(row.id) } }
        }
        .sheet(isPresented: $seeks) { TwinsView(row: row, model: model) }
    }

    @ViewBuilder private var choice: some View {
        switch row.choice {
        case .match:
            Button("Not the same") { model.isNotTheSame(row.id) }.tint(.secondary)
                .accessibilityLabel(say("\(row.title) is not the same"))
        case .category(let name):
            Button(name, action: pick)
                .accessibilityHint("Changes the category")
        case .payment:
            Button("Something else", action: pick).tint(.secondary)
                .accessibilityLabel(say("\(row.title) is something else"))
        case .undecided:
            Button("Choose category", action: pick).tint(.secondary)
                .accessibilityLabel(say("Choose a category for \(row.title)"))
        }
    }

    @ViewBuilder private var decision: some View {
        switch row.choice {
        case .match:
            Button("Match", systemImage: "link") { Task { await model.match(row.id) } }
                .accessibilityLabel(say("Match \(row.title)"))
                .mainButton()
        case .category:
            Button("Confirm", systemImage: "checkmark") { Task { await model.confirm(row.id) } }
                .accessibilityLabel(say("Confirm \(row.title)"))
                .mainButton()
        case .payment:
            Button("Record payment", systemImage: "checkmark") { Task { await model.pay(row.id) } }
                .accessibilityLabel(say("Record payment, \(row.title)"))
                .mainButton()
        case .undecided:
            Button("Skip") { Task { await model.skip(row.id) } }.tint(.secondary)
                .accessibilityLabel(say("Skip \(row.title)"))
        }
    }
}

/// What is in the book already for the same amount, on any day.
private struct TwinsView: View {
    let row: ReviewRow
    let model: ReviewModel
    @State private var twins: [Twin]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(twins ?? []) { twin in
                        Button {
                            dismiss()
                            Task { await model.match(row.id, with: twin.id) }
                        } label: {
                            SaldimaRow(title: twin.title, subtitle: twin.day) { EmptyView() } trailing: { Text(row.amount).font(.saldimaRowAmount) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    if twins?.isEmpty == false { Text("Tap the one that it is. Nothing is added to your book.") }
                }
            }
            .overlay {
                if twins == nil { ProgressView() } else if twins?.isEmpty == true {
                    ContentUnavailableView("Nothing found", systemImage: "magnifyingglass", description: Text(say("This account has no entry for \(row.amount) that is not reconciled yet.")))
                }
            }
            .navigationTitle(row.title)
            .navigationSubtitle(row.detail)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { twins = await model.twins(of: row.id) }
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
                            .accessibilityLabel(say("Restore \(row.title)"))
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
