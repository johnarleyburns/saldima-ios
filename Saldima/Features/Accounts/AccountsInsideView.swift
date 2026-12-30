// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// New numbers for the accounts inside another.
struct NumberAccountsView: View {
    @State var model: AccountsInsideModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
            Section {
                LabeledContent("Starts with") {
                    TextField("Nothing", text: $model.prefix).multilineTextAlignment(.trailing).autocorrectionDisabled()
                }
                LabeledContent("Steps of") {
                    TextField("Steps of", value: $model.interval, format: .number.grouping(.never)).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                Stepper(value: $model.shownDigits, in: model.allowedDigits) {
                    LabeledContent("Digits", value: model.shownDigits, format: .number)
                }
            }
            Section {
                ForEach(model.examples, id: \.self) { Text($0).monospacedDigit() }
            } header: {
                Text("First and last")
            } footer: {
                Text("The numbers that these accounts have now are replaced.")
            }
        }
        .disabled(model.isWorking)
        .navigationTitle("Number accounts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") { Task { await model.number() } }.disabled(!model.canNumber)
            }
        }
        .announces(model.problem)
        .onChange(of: model.isDone) { _, isDone in if isDone { dismiss() } }
    }
}

/// The same color or switches for an account and all inside it.
struct PassOnView: View {
    @State var model: AccountsInsideModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment

    var body: some View {
        Form {
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
            Section {
                Picker("Color", selection: $model.colorChoice) {
                    ForEach(AccountsInsideModel.ColorChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if model.colorChoice == .given {
                    ColorPicker("Color", selection: $model.color.shown(in: environment), supportsOpacity: false)
                }
                if model.colorChoice != .asIs {
                    Toggle("Also where there is a color already", isOn: $model.replacesColors)
                }
            }
            Section {
                Picker("Only groups other accounts", selection: $model.isGroup) { choices }
                Picker("Hidden", selection: $model.isHidden) { choices }
            } footer: {
                Text("This changes the account itself and all accounts inside it.")
            }
        }
        .disabled(model.isWorking)
        .navigationTitle("Same settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") { Task { await model.passOn() } }.disabled(!model.canPassOn)
            }
        }
        .announces(model.problem)
        .onChange(of: model.isDone) { _, isDone in if isDone { dismiss() } }
    }

    private var choices: some View {
        ForEach(AccountsInsideModel.Choice.allCases, id: \.self) { Text($0.title).tag($0) }
    }
}

extension Color {
    init(_ color: AccountColor) { self.init(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255) }
}

extension Binding where Value == AccountColor {
    /// For the system's color picker.
    func shown(in environment: EnvironmentValues) -> Binding<Color> {
        Binding<Color> { Color(wrappedValue) } set: { color in
            let parts = color.resolve(in: environment)
            wrappedValue = AccountColor(redPart: Double(parts.red), greenPart: Double(parts.green), bluePart: Double(parts.blue))
        }
    }
}
