// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Statements downloaded from the bank: which files, which account, and add.
struct ImportView: View {
    let app: AppModel
    @Bindable var model: ImportModel
    @State private var isPicking = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                files
                if model.files.contains(where: \.isUsable), model.outcome == nil {
                    choices
                    if let totals = model.totals { check(totals) }
                }
                if let outcome = model.outcome {
                    Section {
                        Label(outcome, systemImage: "checkmark.circle.fill")
                        Text("They wait in Review. The files are kept with your book.").foregroundStyle(.secondary)
                    }
                }
                if let problem = model.problem {
                    Section { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                }
            }
            .navigationTitle("Import statements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: model.outcome == nil ? .cancellationAction : .confirmationAction) {
                    Button(model.outcome == nil ? "Cancel" : "Done") { dismiss() }.disabled(model.isWorking)
                }
                if model.outcome == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        if model.isWorking {
                            ProgressView()
                        } else {
                            Button("Add") { Task { await model.add() } }.disabled(!model.canAdd)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.isWorking)
        .announces(model.outcome)
        .announces(model.problem)
        .coveredWhenAway(app)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                var files: [(name: String, data: Data)] = []
                for url in urls { files.append((url.lastPathComponent, await BookFile.contents(of: url))) }
                await model.read(files)
            }
        }
        .task {
            #if DEBUG
            if TapTestBook.isWanted { await model.read([TapTestBook.statement]) }
            #endif
        }
    }

    private var files: some View {
        Section {
            ForEach(model.files) { file in
                SaldimaRow(title: file.name, subtitle: file.summary) {
                    Image(systemName: file.isUsable ? "doc.text" : "exclamationmark.triangle")
                        .foregroundStyle(file.isUsable ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.saldimaWarning))
                        .accessibilityHidden(true)
                } trailing: {
                    EmptyView()
                }
                .accessibilityElement(children: .combine)
            }
            if model.outcome == nil {
                Button(model.files.isEmpty ? "Choose files" : "Choose other files") { isPicking = true }.disabled(model.isWorking)
            }
        } footer: {
            if model.files.isEmpty {
                Text("On your bank's website, download the account's transactions as QFX, OFX, QIF or CSV. You can pick several files of one account at once.")
            }
        }
    }

    private var choices: some View {
        Section {
            Picker("Account", selection: Binding(get: { model.account }, set: { model.choose($0) })) {
                Text("Choose").tag(Guid?.none)
                ForEach(model.accounts) { Text($0.name).tag(Guid?.some($0.id)) }
            }
            if model.asksForDates {
                Picker("Dates", selection: Binding(
                    get: { model.isDayFirst }, set: { new in Task { await model.setDayFirst(new) } }
                )) {
                    Text("Month first").tag(false)
                    Text("Day first").tag(true)
                }
            }
        } footer: {
            if model.asksForDates { Text("The dates could be read either way. Check them against the days above.") }
        }
    }

    private func check(_ totals: (moneyIn: String, moneyOut: String)) -> some View {
        Section {
            LabeledContent("Money in", value: totals.moneyIn)
            LabeledContent("Money out", value: totals.moneyOut)
            Toggle("Turn around", isOn: $model.isTurnedAround)
            if !model.warnings.isEmpty {
                DisclosureGroup("\(model.warnings.count) lines left out") {
                    ForEach(Array(model.warnings.enumerated()), id: \.offset) { Text($0.element).font(.callout) }
                }
            }
        } footer: {
            Text("Compare these with the statement. Some banks write purchases on a card as positive amounts.")
        }
    }
}
