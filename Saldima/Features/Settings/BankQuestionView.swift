// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

import SaldimaClient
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
                Text("Open your bank's app, confirm it there, and come back.")
            }
        case .method(let names): list(names, title: say("How do you want to confirm it?"))
        case .device(let names): list(names, title: say("Which phone or device?"))
        case .payee(let typed, let check): payee(typed, check)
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

    /// The bank's own words have to be seen before anything is sent.
    private func payee(_ typed: String, _ check: PayeeCheck) -> some View {
        Section {
            Label(title(of: check), systemImage: "exclamationmark.triangle").foregroundStyle(Color.saldimaProblem)
            LabeledContent("You entered") { Text(typed) }
            if case .close(let name) = check.result, !name.isEmpty { LabeledContent("The account belongs to") { Text(name) } }
            if case .notPossible(let reason) = check.result, !reason.isEmpty { Text(reason) }
            if !check.notice.isEmpty { Text(check.notice) }
            Button("Send it all the same", role: .destructive) { talk.reply("yes") }
        } header: {
            Text("Payee")
        } footer: {
            Text("If the account belongs to somebody else, you may not get the money back.")
        }
    }

    private func title(of check: PayeeCheck) -> String {
        switch check.result {
        case .match: say("The name belongs to this account.")
        case .close: say("The name is not quite the one of this account.")
        case .noMatch: say("The name is not the one of this account.")
        case .notPossible: say("The bank could not check the name.")
        }
    }

    private func list(_ names: [String], title: String) -> some View {
        Section(title) {
            ForEach(names.indices, id: \.self) { place in Button(names[place]) { talk.reply(String(place)) } }
        }
    }
}
