// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// What was typed in Find, as a question for the assistant. Only for who has connected one.
struct AskSection: View {
    private struct Moving: Identifiable {
        let moves: [ProposedMove]
        var id: Int { moves.count }
    }

    let app: AppModel
    let session: Session
    let words: String
    /// Above it, where nobody typed the question.
    var title: String?
    @State private var asksToSend = false
    @State private var entry: EntryModel?
    @State private var moving: Moving?

    var body: some View {
        let model = session.ask
        if let assistant = app.assistant.assistant, let service = app.assistant.service, !words.isEmpty {
            Section {
                if let asking = model.asking {
                    LabeledContent(asking) { ProgressView() }
                } else if let answer = model.answer(to: words) {
                    Text(answer.text).textSelection(.enabled)
                        // Of two sheets on one section only the first opens. This row stays when the changes are made.
                        .sheet(item: $moving) { moving in MovesView(moves: moving.moves) { await session.make($0) } }
                    if !answer.unknown.isEmpty {
                        Label(say("Not found in your book: \(answer.unknown.joined(separator: "; "))"), systemImage: "exclamationmark.triangle").foregroundStyle(Color.saldimaProblem)
                    }
                    ForEach(answer.entries) { proposed in
                        Button { entry = session.entry(proposed: proposed) } label: {
                            Label(say("Look at it and save: \(proposed.text)"), systemImage: "square.and.pencil")
                        }
                    }
                    if !answer.moves.isEmpty {
                        Button { moving = Moving(moves: answer.moves) } label: { Label(say("Suggested changes: \(count: answer.moves.count)"), systemImage: "arrow.triangle.swap") }
                    }
                } else {
                    Button(say("Ask \(service.name)"), systemImage: "sparkles") {
                        if app.assistant.isAllowed(.questions) { Task { await model.ask(assistant, words) } } else { asksToSend = true }
                    }
                    .confirmationDialog(say("Send this to \(service.company)?"), isPresented: $asksToSend, titleVisibility: .visible) {
                        Button("Send and ask") {
                            Task {
                                await app.assistant.allow(.questions)
                                await model.ask(assistant, words)
                            }
                        }
                    } message: {
                        Text("It gets your question and the names of your accounts, and then whatever it asks for to answer: days, names, amounts and balances from this book. Long numbers are taken out. It can change nothing. You are not asked again.")
                    }
                }
                if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
            } header: {
                if let title { Text(title) }
            } footer: {
                if let answer = model.answer(to: words) { Text(answer.basis) }
            }
            .sheet(item: $entry) { EntryView(app: app, model: $0) }
        }
    }
}
