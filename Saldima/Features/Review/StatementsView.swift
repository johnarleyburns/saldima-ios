// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Every statement that was imported, by account and month.
struct StatementsView: View {
    let app: AppModel
    let session: Session
    let model: StatementsModel
    @State private var asksToGoBack = false

    var body: some View {
        List {
            AskAssistant(app: app, model: session.review)
            if let saving = model.saving { LabeledContent(saving) { ProgressView() } }
            if let outcome = model.outcome { Label(outcome, systemImage: "checkmark.circle").foregroundStyle(.secondary) }
            ForEach(model.sections) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in
                        NavigationLink {
                            StatementLinesView(app: app, session: session, model: model, id: row.id)
                        } label: {
                            StatementRow(row: row)
                        }
                    }
                }
            }
            if model.isKnown, model.sections.isEmpty { ContentUnavailableView("No statements", systemImage: "doc.text") }
        }
        .disabled(model.saving != nil)
        .overlay {
            if !model.isKnown {
                if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.load() } } else { ProgressView() }
            }
        }
        .navigationTitle("Statements")
        .navigationBarBackButtonHidden(model.saving != nil)
        .toolbar {
            if model.undo != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Undo", systemImage: "arrow.uturn.backward") { asksToGoBack = true }.disabled(model.saving != nil)
                        .confirmationDialog("Go back to before the last save?", isPresented: $asksToGoBack, titleVisibility: .visible) {
                            Button("Go back", role: .destructive) { Task { await model.goBack() } }
                        } message: {
                            Text(say("The book and its list of bank transactions return to how they were \(model.undo ?? ""). Whatever you entered since then is gone too."))
                        }
                }
            }
        }
        .savesStatements(model)
        .safeAreaInset(edge: .bottom) {
            if model.ready > 0, model.saving == nil {
                Button { Task { await model.saveReady() } } label: {
                    Text(model.ready == 1 ? say("Save the one that is ready") : say("Save \(count: model.ready) that are ready")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.saldimaOnAccent)
                .controlSize(.large)
                .padding(.horizontal)
                .padding(.bottom, Spacing.s)
            }
        }
        .task { await model.load() }
    }
}

private struct StatementRow: View {
    let row: StatementsModel.Row

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(row.title)
                Text(words).font(.callout).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(row.state == .reconciled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .accessibilityElement(children: .combine)
    }

    private var words: String {
        switch row.state {
        case .undecided(let count): count == 1 ? say("1 needs a category") : say("\(count: count) need a category")
        case .ready: say("Ready to save")
        case .waits: say("Ready, after the one before it")
        case .noBalance: say("Saved. The file has no closing balance, so use Reconcile in the account.")
        case .reconciled: say("Reconciled")
        }
    }

    private var icon: String {
        switch row.state {
        case .undecided: "questionmark.circle"
        case .ready: "circle.dashed"
        case .waits: "clock"
        case .noBalance: "circle"
        case .reconciled: "checkmark.circle.fill"
        }
    }
}

/// What one statement still brings to the book.
private struct StatementLinesView: View {
    let app: AppModel
    let session: Session
    let model: StatementsModel
    let id: String
    @State private var picking: ReviewRow?

    var body: some View {
        List {
            if let row = model.row(id) {
                Section {
                    StatementRow(row: row)
                    LabeledContent("Period", value: row.period)
                    if let closing = row.closing { LabeledContent("Closing balance", value: closing) }
                }
            }
            if let saving = model.saving { LabeledContent(saving) { ProgressView() } }
            ForEach(model.open(id)) { row in
                Section { ReviewCard(row: row, model: session.review) { picking = row } }
            }
        }
        .listSectionSpacing(.compact)
        .disabled(model.saving != nil)
        .navigationTitle(model.row(id)?.title ?? say("Statement"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.saving != nil)
        .savesStatements(model)
        .safeAreaInset(edge: .bottom) {
            if model.row(id)?.state == .ready, model.saving == nil {
                Button { Task { await model.save(id) } } label: { Text("Save and reconcile").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent)
                    .foregroundStyle(Color.saldimaOnAccent)
                    .controlSize(.large)
                    .padding(.horizontal)
                    .padding(.bottom, Spacing.s)
            }
        }
        .sheet(item: $picking) { row in
            CategoryPicker(app: app, title: say("Choose category"), subtitle: "\(row.title) \u{B7} \(row.amount)") {
                CategoryList(session.overview.overview?.accounts ?? [], for: row.item, search: $0)
            } choose: {
                session.review.choose($0, for: row.id)
            }
        }
    }
}

private extension View {
    func savesStatements(_ model: StatementsModel) -> some View {
        announces(model.saving)
            .announces(model.outcome)
            .alert("Not finished", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(model.problem ?? "")
            }
    }
}
