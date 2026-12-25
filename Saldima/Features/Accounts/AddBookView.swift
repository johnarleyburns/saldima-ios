// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaPresentation

/// Adds another company to the account, and opens it.
struct AddBookView: View {
    let app: AppModel
    let books: BooksModel
    @State var currency: String
    @State private var name = ""
    @State private var template = BookTemplate.smallBusiness
    @Environment(\.dismiss) private var dismiss

    init(app: AppModel, books: BooksModel, currency: String) {
        self.app = app
        self.books = books
        _currency = State(initialValue: currency)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textContentType(.organizationName)
                    Picker("Starting accounts", selection: $template) {
                        ForEach(BookTemplate.allCases) { Text($0.name).tag($0) }
                    }
                    Picker("Currency", selection: $currency) {
                        ForEach(Locale.commonISOCurrencyCodes, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    if let problem = books.addProblem {
                        Text(problem).foregroundStyle(Color.saldimaProblem)
                    } else {
                        Text("Each book has its own accounts and reports. There is no extra charge.")
                    }
                }
            }
            .navigationTitle("Add a book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if books.isAdding {
                        ProgressView()
                    } else {
                        Button("Add") {
                            Task { if await books.add(name: name, template: template, currency: currency) { dismiss() } }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .disabled(books.isAdding)
        }
        .coveredWhenAway(app)
        .interactiveDismissDisabled(books.isAdding)
        .announces(books.addProblem)
        .onDisappear { books.forgetAddProblem() }
    }
}
