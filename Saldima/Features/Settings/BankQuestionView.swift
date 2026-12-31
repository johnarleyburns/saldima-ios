// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

import SaldimaCore
import SaldimaPresentation

/// What a bank wants to know, by itself, while it is being checked.
struct BankQuestionView: View {
    let app: AppModel
    let talk: BankTalkModel

    var body: some View {
        NavigationStack {
            Form { BankQuestionSections(talk: talk) }
                .navigationTitle(talk.bank)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { talk.giveUp() } } }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
        .coveredWhenAway(app)
    }
}

struct BankQuestionSections: View {
    let talk: BankTalkModel
    @State private var typed = ""

    var body: some View {
        switch talk.question {
        case .pin:
            Section {
                SecureField("PIN", text: $typed)
                sendButton(say("Continue"))
            } header: {
                Text("Your online banking")
            } footer: {
                Text("It goes only to your bank and is not kept.")
            }
        case .tan(let text, let picture):
            Section {
                if let image = picture.flatMap(UIImage.init(data:)) {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit().frame(maxWidth: .infinity)
                        .accessibilityLabel("The picture for your bank's app or device")
                }
                if !text.isEmpty { Text(text) }
                TextField("TAN", text: $typed).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.oneTimeCode)
                sendButton(say("Continue"))
            } header: {
                Text("Your bank asks for a TAN")
            }
        case .app(let text):
            Section {
                if !text.isEmpty { Text(text) }
                LabeledContent("Waiting for you") { ProgressView() }
            } header: {
                Text("Confirm it in your bank's app")
            } footer: {
                Text("Open your bank's app, confirm the access there, and come back.")
            }
        case .method(let names): list(names, title: say("How do you want to confirm it?"))
        case .device(let names): list(names, title: say("Which phone or device?"))
        case nil: EmptyView()
        }
    }

    private func sendButton(_ title: String) -> some View {
        Button(title) {
            let text = typed
            typed = ""
            talk.reply(text)
        }
        .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func list(_ names: [String], title: String) -> some View {
        Section(title) {
            ForEach(names.indices, id: \.self) { place in Button(names[place]) { talk.reply(String(place)) } }
        }
    }
}
