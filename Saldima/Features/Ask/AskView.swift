// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Hands a question to ChatGPT or Claude.
struct AskView: View {
    let app: AppModel
    let subject: AskSubject
    @State private var question: String
    @State private var isCopied = false
    @AppStorage(SettingsKeys.assistant) private var usual = Assistant.chatGPT
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(app: AppModel, subject: AskSubject) {
        self.app = app
        self.subject = subject
        _question = State(initialValue: subject.usual)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Question", text: $question, axis: .vertical).lineLimit(1...4)
                }
                Section {
                    // The one used last comes first.
                    ForEach([usual] + Assistant.allCases.filter { $0 != usual }) { assistant in
                        Button {
                            usual = assistant
                            openURL(assistant.link(subject.text(question)))
                            dismiss()
                        } label: {
                            SaldimaRow(title: assistant.name, subtitle: "Opens with your question filled in") {
                                EmptyView()
                            } trailing: {
                                Image(systemName: "arrow.up.right").accessibilityHidden(true)
                            }
                        }
                    }
                    Button(isCopied ? "Copied" : "Copy the question", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = subject.text(question)
                        isCopied = true
                    }
                } footer: {
                    Text("Your question and a reference number are sent. The assistant reads the details from Saldima, if you have connected it.")
                }
            }
            .navigationTitle("Ask about this")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .coveredWhenAway(app)
    }
}

extension View {
    /// The button that asks about what is on this screen.
    func asks(_ app: AppModel, about subject: AskSubject?) -> some View { modifier(Asks(app: app, subject: subject)) }
}

private struct Asks: ViewModifier {
    let app: AppModel
    let subject: AskSubject?
    @State private var asking: AskSubject?

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Ask an assistant", systemImage: "sparkle") { asking = subject }
                        .disabled(subject == nil)
                }
            }
            .sheet(item: $asking) { AskView(app: app, subject: $0) }
    }
}
