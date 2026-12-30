// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Turns on prices from the internet with the person's own key, and says for which shares.
struct OnlinePricesView: View {
    let model: QuotesModel
    @State private var key = ""

    var body: some View {
        Form {
            if model.isConnected {
                Section {
                    CheckPricesButton(model: model)
                } footer: {
                    Text(model.news ?? say("Saldima asks \(model.serviceName) only when you tap this. A free key has about 25 questions a day, one for each share and currency."))
                }
                if !model.shares.isEmpty {
                    Section {
                        ForEach(model.shares) { share in
                            Toggle(isOn: Binding(get: { share.isOn }, set: { isOn in Task { await model.set(share, isOn) } })) {
                                VStack(alignment: .leading, spacing: Spacing.xxs) {
                                    Text(share.unit.name.isEmpty ? share.unit.code : share.unit.name)
                                    Text([share.unit.code, model.detail(of: share)].joined(separator: " · ")).font(.saldimaCaption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(model.isWorking)
                    } header: {
                        Text("Shares")
                    } footer: {
                        Text("This is the same switch as Get Online Quotes in GnuCash. Shares outside the US need the symbol with its market, such as TSCO.LON.")
                    }
                }
                Section {
                    Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
                } footer: {
                    Text("This deletes the key from this iPhone.")
                }
            } else {
                Section {
                    Link(say("Get a free key from \(model.serviceName)"), destination: model.keyPage)
                } footer: {
                    Text(say("\(model.serviceName) is a price service that GnuCash uses too. It learns which shares and currencies you ask for, but not how many you have. Its free key is for personal use."))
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
                    Text(say("The key stays in this iPhone's Keychain and goes only to \(model.serviceName). Connecting sends nothing from your book."))
                }
            }
            if let problem = model.problem {
                Section { Text(problem).foregroundStyle(Color.saldimaProblem) }
            }
        }
        .navigationTitle("Online prices")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .announces(model.problem ?? model.news)
    }

    private func connect() async {
        await model.connect(key)
        if model.isConnected { key = "" }
    }
}

struct CheckPricesButton: View {
    let model: QuotesModel

    var body: some View {
        Button { Task { await model.get() } } label: {
            HStack {
                Text("Check prices now")
                if model.isWorking {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(model.isWorking || !model.hasChosen)
    }
}
