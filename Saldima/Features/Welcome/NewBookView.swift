// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore
import SwiftUI

import SaldimaBook
import SaldimaPresentation

/// Starts a book without a file.
struct NewBookView: View {
    let app: AppModel
    @State private var name = ""
    @State private var template = BookTemplates.smallBusiness
    @State private var currency = Self.currencies.contains(Self.own) ? Self.own : "USD"
    @Environment(\.dismiss) private var dismiss

    private static let own = Locale.current.currency?.identifier ?? "USD"
    /// Amounts have two decimals everywhere in the app so far.
    private static let currencies = Locale.commonISOCurrencyCodes.filter { code in
        let format = NumberFormatter()
        format.numberStyle = .currency
        format.currencyCode = code
        return format.maximumFractionDigits == 2
    }

    private var plainName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textContentType(.organizationName)
                    Picker("Currency", selection: $currency) {
                        ForEach(Self.currencies, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                }
                Section {
                    Picker("Starting accounts", selection: $template) {
                        ForEach(BookTemplates.all) { Text(say(Phrase(stringLiteral: $0.name))).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text(say(Phrase(stringLiteral: template.description)))
                }
            }
            .navigationTitle("New book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        dismiss()
                        Task { await app.start(template, named: plainName, currency: currency) }
                    }
                    .disabled(plainName.isEmpty)
                }
            }
        }
        .coveredWhenAway(app)
    }
}
