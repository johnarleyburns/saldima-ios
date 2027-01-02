// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// What does not add up, and below it what only looks wrong.
struct CheckBookView: View {
    private struct Opened: Identifiable {
        let header: TransactionHeader
        var id: Guid { header.id }
    }

    private struct Moving: Identifiable {
        let moves: [ProposedMove]
        var id: String { moves.map(\.move.splitId.description).joined() }
    }

    let app: AppModel
    let session: Session
    @State private var model: BookCheckModel
    @State private var opened: Opened?
    @State private var moving: Moving?
    @State private var whole: Set<String> = []
    @State private var asksToRepair = false
    /// So many of a kind are shown until somebody wants all.
    private let most = 20

    init(app: AppModel, session: Session) {
        (self.app, self.session) = (app, session)
        _model = State(initialValue: session.bookCheck())
    }

    var body: some View {
        List {
            Section {
                ForEach(model.found, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(Color.saldimaProblem) }
                if !model.found.isEmpty {
                    Button("Repair") { asksToRepair = true }
                        .confirmationDialog("Repair these entries?", isPresented: $asksToRepair, titleVisibility: .visible) {
                            Button("Repair") { Task { await model.repair() } }
                        }
                }
                if let notice = model.notice { Text(notice) }
                if !model.isAudited, model.isWorking { ProgressView().frame(maxWidth: .infinity) }
            } footer: {
                if !model.found.isEmpty { Text("What is missing goes to Imbalance or Orphan, as in GnuCash. You can move it from there.") }
            }
            if model.isAudited, !model.showsFine {
                AskSection(app: app, session: session, words: say("Go through my book like an auditor. What is wrong, what is missing, and what should I change?"), title: Feature.assistant.title)
            }
            ForEach(model.groups) { group in
                Section {
                    ForEach(whole.contains(group.id) ? group.findings : Array(group.findings.prefix(most))) { row($0) }
                    if group.findings.count > most, !whole.contains(group.id) { Button(say("Show all")) { whole.insert(group.id) } }
                    let moves = model.moves(in: group)
                    if !moves.isEmpty, !model.showsFine { Button(say("Suggested changes: \(count: moves.count)")) { moving = Moving(moves: moves) } }
                } header: {
                    Text(group.title)
                } footer: {
                    if let explanation = group.explanation { Text(explanation) }
                }
            }
            if model.countFine > 0 {
                Section { Toggle("Show what you said is fine", isOn: $model.showsFine) }
            }
        }
        .disabled(model.isWorking)
        .announces(model.notice)
        .navigationTitle(Feature.check.title)
        .navigationBarTitleDisplayMode(.inline)
        // Again after every change, whoever made it.
        .task(id: session.overview.changes) { await model.load() }
        .sheet(item: $opened) { one in
            NavigationStack {
                TransactionView(app: app, session: session, model: session.transaction(one.header))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { opened = nil } } }
                    .opensRoutes(app: app, session: session)
            }
        }
        .sheet(item: $moving) { moving in MovesView(moves: moving.moves) { await model.make($0) } }
    }

    @ViewBuilder private func row(_ finding: AuditBook.Finding) -> some View {
        let detail = model.detail(of: finding)
        let content = SaldimaRow(title: model.title(of: finding), subtitle: detail.isEmpty ? nil : detail) { EmptyView() } trailing: {
            Text(model.amount(of: finding)).font(.saldimaRowAmount)
        }
        Group {
            if let header = model.header(of: finding) {
                Button { opened = Opened(header: header) } label: { content }.buttonStyle(.plain)
            } else {
                content
            }
        }
        .swipeActions { fine(finding) }
        .contextMenu { fine(finding) }
    }

    private func fine(_ finding: AuditBook.Finding) -> some View {
        Button(finding.isFine ? say("Take back") : say("It is fine"), systemImage: finding.isFine ? "arrow.uturn.backward" : "checkmark") {
            Task { await model.setFine(finding, !finding.isFine) }
        }
    }
}

/// Changes that were suggested. Each can be left out, and nothing happens before the button.
struct MovesView: View {
    let moves: [ProposedMove]
    let make: ([ProposedMove]) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var left: Set<ProposedMove.ID> = []
    @State private var isWorking = false

    var body: some View {
        let chosen = moves.filter { !left.contains($0.id) }
        NavigationStack {
            List {
                Section {
                    ForEach(moves) { move in
                        Toggle(isOn: Binding(get: { !left.contains(move.id) }, set: { if $0 { left.remove(move.id) } else { left.insert(move.id) } })) {
                            SaldimaRow(title: move.text.isEmpty ? say("No description") : move.text, subtitle: "\(move.from) \u{2192} \(move.to)") { EmptyView() } trailing: {
                                Text(move.amount).font(.saldimaRowAmount)
                            }
                        }
                    }
                } footer: {
                    Text("Only the category changes. Days and amounts stay as they are.")
                }
            }
            .navigationTitle(say("Suggested changes: \(count: chosen.count)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        isWorking = true
                        Task {
                            await make(chosen)
                            dismiss()
                        }
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
        .disabled(isWorking)
        .interactiveDismissDisabled(isWorking)
    }
}
