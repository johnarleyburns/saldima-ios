// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Asks for categories. Only for who has connected an assistant.
struct AskAssistant: View {
    let app: AppModel
    let model: ReviewModel
    @State private var asksToSend = false

    var body: some View {
        if let asking = model.asking {
            LabeledContent(asking) { ProgressView() }
        } else if let assistant = app.assistant.assistant, let service = app.assistant.service, model.undecided > 0 {
            Button(say("Ask \(service.name) for categories"), systemImage: "sparkles") {
                if app.assistant.isAllowed(.categories) { Task { await model.ask(assistant) } } else { asksToSend = true }
            }
            .confirmationDialog(say("Send this to \(service.company)?"), isPresented: $asksToSend, titleVisibility: .visible) {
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
}
