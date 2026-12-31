// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Sign up with a service for the country, paste its token, choose the accounts.
struct ConnectBankView: View {
    let app: AppModel
    let model: ConnectBankModel
    let talk: BankTalkModel
    /// Shown by itself, so it says what it is for, and that it can wait.
    var isOffer = false
    var notNow: () -> Void = {}
    @State private var country = Locale.current.region?.identifier ?? "US"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if talk.question != nil { BankQuestionSections(talk: talk) }
                switch model.step {
                case .token where model.isWorking && model.hasGermanBanks && country == "DE": EmptyView()
                case .token: token
                case .choosing: choosing
                case .done:
                    Label("Connected", systemImage: "checkmark.circle.fill")
                    Text("New transactions will wait for you in Review.").foregroundStyle(.secondary)
                }
                if let problem = model.problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                        if model.canTryAgain {
                            Button("Try again") { Task { await model.tryAgain() } }
                        }
                    }
                }
                // Not while it waits for the person.
                if model.isWorking, talk.question == nil {
                    LabeledContent("Asking your bank") { ProgressView() }
                }
            }
            .navigationTitle(isOffer ? "" : say("Link a bank"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: model.step == .done ? .confirmationAction : .cancellationAction) {
                    Button(model.step == .done ? say("Done") : isOffer && model.step == .token ? say("Not now") : say("Cancel")) {
                        // While the bank waits, this only takes the question back.
                        if model.isWorking { return talk.giveUp() }
                        if isOffer, model.step == .token { notNow() }
                        dismiss()
                    }
                    .disabled(model.isWorking && talk.question == nil)
                }
                if model.step == .choosing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Link") { Task { await model.link() } }.disabled(!model.canLink)
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.isWorking)
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear { talk.isInline = true }
        .onDisappear { talk.isInline = false }
    }

    @ViewBuilder private var token: some View {
        if isOffer {
            VStack(spacing: Spacing.m) {
                Image(systemName: "building.columns.fill").font(.saldimaLargeTitle).foregroundStyle(.tint).accessibilityHidden(true)
                Text("Link your bank account").font(.saldimaHeading).multilineTextAlignment(.center)
                Text("New transactions then come in by themselves, ready to check and file. Saldima can read them, and can never move money.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
        Section {
            Picker("Your bank is in", selection: $country) {
                ForEach(countries, id: \.code) { Text($0.name).tag($0.code) }
            }
            .pickerStyle(.navigationLink)
        }
        let services = BankService.serving(country)
        if country == "DE", model.hasGermanBanks {
            german
            if !services.isEmpty { Section { DisclosureGroup("Other services") { others(services) } } }
        } else if let first = services.first {
            Section {
                Link(say("Sign up with \(first.name)"), destination: first.site)
                Text(first.hint)
                if services.count > 1 {
                    DisclosureGroup("Other services") {
                        others(Array(services.dropFirst()))
                    }
                }
            } header: {
                Text("1. Get a setup token")
            } footer: {
                Text(say("\(first.name) is a separate paid service that reads your bank for you. See its site for the price and whether it has your bank. Saldima has no agreement with it and earns nothing from it."))
            }
        } else {
            Section {
                Text("We know of no simple service for banks in this country yet. If yours gives out SimpleFIN setup tokens, it works here too. You can always import the files that your bank offers for download: tap Import statements in Review.")
            } header: {
                Text("1. Get a setup token")
            }
        }
        Section {
            // The clipboard is read when this is tapped, and at no other time.
            PasteButton(payloadType: String.self) { texts in
                guard let text = texts.first else { return }
                Task { await model.paste(text) }
            }
            .disabled(model.isWorking)
        } header: {
            Text(country == "DE" && model.hasGermanBanks ? say("Or paste a setup token of another service") : say("2. Paste it here"))
        } footer: {
            Text("It works once. This iPhone keeps the connection in its Keychain and asks the service itself. A new iPhone needs a new token.")
        }
    }

    private func others(_ services: [BankService]) -> some View {
        ForEach(services) { service in
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Link(service.name, destination: service.site)
                Text(service.hint).font(.saldimaNote).foregroundStyle(.secondary)
            }
        }
    }

    /// Straight from this phone to the bank.
    @ViewBuilder private var german: some View {
        @Bindable var model = model
        Section {
            TextField("Bank number", text: $model.german.bank).keyboardType(.numberPad)
            if let bank = model.germanBank { Text(bank.name) } else { TextField("FinTS address", text: $model.german.address).keyboardType(.URL) }
        } header: {
            Text("Your bank")
        } footer: {
            if model.germanBank == nil { Text("The bank number (BLZ) has eight digits. The address starts with https:// and is on your bank's help pages about FinTS or HBCI.") }
        }
        Section {
            TextField("User name", text: $model.german.user)
            TextField("Customer number, if you have one", text: $model.german.customer)
            SecureField("PIN", text: $model.german.pin)
            Toggle("Keep the PIN in the Keychain", isOn: $model.german.keepsPin)
            Button("Connect") { Task { await model.connectGerman() } }.disabled(!model.canConnectGerman)
        } header: {
            Text("Your online banking")
        } footer: {
            Text("This iPhone asks your bank directly, with nothing in between. Saldima can read your accounts, and can never move money. Without the PIN in the Keychain, you enter it each time.")
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }

    /// By name, in the phone's language, and with the phone's own among them.
    private var countries: [(code: String, name: String)] {
        BankService.countries.union([country, Locale.current.region?.identifier ?? "US"])
            .map { ($0, Locale.current.localizedString(forRegionCode: $0) ?? $0) }
            .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    private var choosing: some View {
        Section {
            ForEach(model.rows) { row in
                if row.isLinked {
                    LabeledContent(row.name) { Text("Linked") }
                } else {
                    Picker(row.name, selection: Binding(
                        get: { model.choice(for: row.id) }, set: { model.choose($0, for: row.id) }
                    )) {
                        Text("Do not link").tag(ConnectBankModel.Choice?.none)
                        ForEach(model.options(for: row.id)) { Text($0.name).tag(ConnectBankModel.Choice?.some(.account($0.id))) }
                        Text("New bank account").tag(ConnectBankModel.Choice?.some(.newBank))
                        Text("New credit card").tag(ConnectBankModel.Choice?.some(.newCard))
                    }
                    .pickerStyle(.navigationLink)
                    if let problem = row.problem {
                        Text(problem).font(.saldimaNote).foregroundStyle(Color.saldimaProblem)
                    }
                }
            }
        } header: {
            Text(country == "DE" && model.hasGermanBanks ? say("Choose the accounts") : say("3. Choose the accounts"))
        } footer: {
            Text("Match each one to the account in your book that it belongs to, or have a new one made.")
        }
    }
}
