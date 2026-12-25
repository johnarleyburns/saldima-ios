// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Connects Claude, OpenAI or OpenCode with the person's own key.
struct AssistantView: View {
    let model: AssistantModel
    @State private var service = AssistantService.claude
    @State private var key = ""

    var body: some View {
        Form {
            if let connected = model.service, let version = model.version {
                Section {
                    LabeledContent("Connected", value: connected.name)
                    Picker("Model", selection: Binding(get: { version }, set: { new in Task { await model.choose(new) } })) {
                        ForEach(model.versions) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text("Review offers to ask \(connected.name) for the categories that your book does not know. You see what is sent before the first time, and nothing is saved until you confirm it. \(connected.company) charges your account there.")
                }
                Section {
                    Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
                } footer: {
                    Text("This deletes the key from this iPhone. To make it invalid, delete it at \(connected.name) too.")
                }
            } else {
                Section {
                    Picker("Service", selection: $service) {
                        ForEach(AssistantService.allCases) { Text($0.name).tag($0) }
                    }
                    Link("Get a key from \(service.name)", destination: service.keyPage)
                } footer: {
                    Text("An assistant can suggest categories for transactions that are new to your book. Everything else in Saldima works without one. You need an API key and credit there, which is separate from a ChatGPT or Claude subscription.")
                }
                Section {
                    SecureField("API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { texts in
                        guard let text = texts.first else { return }
                        Task { @MainActor in key = text }
                    }
                    Button { Task { await connect() } } label: {
                        HStack {
                            Text("Connect")
                            if model.isWorking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(key.isEmpty || model.isWorking)
                } footer: {
                    Text("The key stays in this iPhone's Keychain and goes only to \(service.company). Connecting sends nothing from your book.")
                }
            }
            if let problem = model.problem {
                Section { Text(problem).foregroundStyle(Color.saldimaProblem) }
            }
        }
        .navigationTitle("Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
    }

    private func connect() async {
        await model.connect(service, key: key)
        if model.service != nil { key = "" }
    }
}
