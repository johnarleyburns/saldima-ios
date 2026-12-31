// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// The accounts or the entries as a table for a spreadsheet or for desktop GnuCash.
struct ListExportView: View {
    @State var model: ListExportModel

    var body: some View {
        Form {
            Section {
                Picker("What", selection: $model.list) {
                    ForEach(ExportList.List.allCases, id: \.self) { Text(ListExportModel.title(of: $0)).tag(ExportList.List?.some($0)) }
                    Text("Accounts only, as a GnuCash file").tag(ExportList.List?.none)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if model.takesDays {
                Section {
                    Toggle("Only some days", isOn: $model.hasDays)
                    if model.hasDays {
                        DatePicker("From", selection: $model.from, displayedComponents: .date)
                        DatePicker("To", selection: $model.to, in: model.from..., displayedComponents: .date)
                    }
                }
            }
            Section {
                Button { Task { await model.make() } } label: {
                    HStack {
                        Text("Save to Files")
                        if model.isWorking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.isWorking)
            } footer: {
                Text(model.problem ?? (model.list == nil
                    ? say("For another book with the same accounts, such as one for the next year. No amounts, entries, customers or invoices are in it.")
                    : say("The file has the same columns as the one that desktop GnuCash exports. Whoever has it can read it.")))
            }
        }
        .navigationTitle("Export to CSV")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.problem)
        .fileExporter(
            isPresented: Binding(get: { model.file != nil }, set: { if !$0 { model.forget() } }),
            document: model.file.map { TableFile(data: $0.data) }, contentType: model.file?.isBook == true ? .gnuCashBook : .commaSeparatedText, defaultFilename: model.file?.name
        ) { result in
            if case .failure = result { model.problem = say("The copy was not saved. Please try again.") }
        }
    }
}

private extension UTType {
    static let gnuCashBook = UTType(filenameExtension: "gnucash") ?? .xml
}

private struct TableFile: FileDocument {
    static let readableContentTypes = [UTType.commaSeparatedText, .gnuCashBook]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Accounts, prices, customers or vendors from a table.
struct ListImportView: View {
    @State var model: ListImportModel
    @State private var isPicking = false

    var body: some View {
        Form {
            Section {
                Picker("What", selection: Binding(get: { model.list }, set: { list in Task { await model.choose(list) } })) {
                    ForEach(TakeList.List.allCases, id: \.self) { Text(ListImportModel.title(of: $0)).tag($0) }
                }
                Button(model.isRead ? say("Choose another file") : say("Choose a file")) { isPicking = true }
            } footer: {
                if !model.isRead { Text(ListImportModel.columns(of: model.list)) }
            }
            if let outcome = model.outcome { Section { Label(outcome, systemImage: "checkmark.circle.fill") } }
            if let problem = model.problem {
                Section { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
            }
            if model.isRead, model.outcome == nil {
                if model.list == .prices { choices }
                Section(say("\(count: model.usable) of \(count: model.rows.count) to add")) {
                    ForEach(model.rows) { row in
                        SaldimaRow(title: row.title, subtitle: row.summary) { EmptyView() } trailing: { EmptyView() }
                            .foregroundStyle(row.isUsable ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle("Import lists from CSV")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if model.isWorking { ProgressView() } else { Button("Add") { Task { await model.add() } }.disabled(!model.canAdd) }
            }
        }
        .announces(model.outcome)
        .announces(model.problem)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            Task { await model.read(await BookFile.contents(of: url)) }
        }
        .task {
            #if DEBUG
            if TapTestBook.isWanted { await model.read(TapTestBook.accountList) }
            #endif
        }
    }

    private var choices: some View {
        Section {
            if model.asksForDates {
                Picker("Dates", selection: Binding(get: { model.dayFirst }, set: { first in Task { await model.setDayFirst(first) } })) {
                    Text("Month first").tag(false)
                    Text("Day first").tag(true)
                }
            }
            if !model.units.isEmpty {
                Picker("Currency or share", selection: Binding(get: { model.unit }, set: { unit in Task { await model.setUnit(unit) } })) {
                    Text("Choose").tag(UnitCard?.none)
                    ForEach(model.units) { Text(model.name(of: $0)).tag(UnitCard?.some($0)) }
                }
            }
            Toggle("Replace prices in the book", isOn: Binding(get: { model.replacesPrices }, set: { replaces in Task { await model.setReplaces(replaces) } }))
        }
    }
}
