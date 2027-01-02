// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

import SaldimaCore
import SaldimaPresentation

/// Statements downloaded from the bank: which files, which account, and add.
struct ImportView: View {
    let app: AppModel
    @Bindable var model: ImportModel
    @State private var isPicking = false
    @State private var asksToSend = false
    @State private var isConnecting = false
    @State private var entries: EntrySheet?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                files
                if model.unread > 0, model.outcome == nil { pdfs }
                if model.hasEntries, model.outcome == nil { whole }
                if !model.columnNames.isEmpty, model.outcome == nil { columns }
                if model.files.contains(where: \.isUsable), model.outcome == nil {
                    choices
                    if let totals = model.totals { check(totals) }
                }
                if !model.gaps.isEmpty {
                    Section {
                        ForEach(model.gaps, id: \.self) {
                            Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(Color.saldimaWarning)
                        }
                    }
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
                    if model.reading != nil {
                        Button("Stop") { model.stopReading() }
                    } else {
                        Button(model.outcome == nil ? say("Cancel") : say("Done")) { dismiss() }.disabled(model.isWorking)
                    }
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
        // A year of statements takes minutes, and a locked phone stops it.
        .onChange(of: model.reading != nil) { _, isReading in UIApplication.shared.isIdleTimerDisabled = isReading }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $isConnecting) {
            NavigationStack {
                AssistantView(model: app.assistant)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isConnecting = false } } }
            }
            .coveredWhenAway(app)
        }
        .sheet(item: $entries) { sheet in
            NavigationStack {
                ListImportView(app: app, model: sheet.model)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { entries = nil } } }
            }
            .coveredWhenAway(app)
        }
        .announces(model.reading)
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
            if TapTestBook.isWanted { await model.read([TapTestBook.statement] + (TapTestBook.isShowcase ? [] : [("November.pdf", TapTestAssistant.pdf())])) }
            #endif
        }
    }

    private struct EntrySheet: Identifiable {
        let id = UUID()
        let model: ListImportModel
    }

    /// What a statement of one account cannot hold.
    private var whole: some View {
        Section {
            Button("Import entries", systemImage: "square.and.arrow.down.on.square") {
                Task { if let model = await model.entryImport() { entries = EntrySheet(model: model) } }
            }
            .disabled(model.isWorking)
        } footer: {
            Text("With the categories, the parts of an entry and the shares that are in the file.")
        }
    }

    @ViewBuilder private var columns: some View {
        if model.needsColumns {
            Section { columnPickers } header: { Text("Columns") } footer: { Text("Say what stands in which column. Choose either one amount, or money out and money in.") }
        } else {
            Section { DisclosureGroup("Columns") { columnPickers } }
        }
    }

    @ViewBuilder private var columnPickers: some View {
        column(say("Date"), \.date)
        column(say("Description"), \.text)
        column(say("Amount"), \.amount)
        if model.columns.amount == nil {
            column(say("Money out"), \.moneyOut)
            column(say("Money in"), \.moneyIn)
        }
    }

    private func column(_ title: String, _ path: WritableKeyPath<ImportModel.Columns, Int?>) -> some View {
        Picker(title, selection: Binding(get: { model.columns[keyPath: path] }, set: { new in
            var columns = model.columns
            columns[keyPath: path] = new
            Task { await model.setColumns(columns) }
        })) {
            Text("None").tag(Int?.none)
            ForEach(Array(model.columnNames.enumerated()), id: \.offset) { Text(verbatim: $0.element).tag(Int?.some($0.offset)) }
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
                Button(model.files.isEmpty ? say("Choose files") : say("Choose other files")) { isPicking = true }.disabled(model.isWorking)
            }
        } footer: {
            if model.files.isEmpty {
                Text("On your bank's website, download the account's transactions as QFX, OFX, QIF or CSV. PDF statements can be read by an assistant. You can pick several files of one account at once.")
            }
        }
    }

    /// PDFs are made for people. Only an assistant can read them.
    private var pdfs: some View {
        Section {
            if let reading = model.reading {
                LabeledContent(reading) { ProgressView() }
            } else if let assistant = app.assistant.assistant, let service = app.assistant.service {
                Button(model.unread == 1 ? say("Read 1 PDF with \(service.name)") : say("Read \(count: model.unread) PDFs with \(service.name)"), systemImage: "sparkles") {
                    if app.assistant.isAllowed(.statements) { Task { await model.read(with: assistant) } } else { asksToSend = true }
                }
                .disabled(model.isWorking)
                .confirmationDialog(say("Send these statements to \(service.company)?"), isPresented: $asksToSend, titleVisibility: .visible) {
                    Button("Send and read") {
                        Task {
                            await app.assistant.allow(.statements)
                            await model.read(with: assistant)
                        }
                    }
                } message: {
                    Text("It gets all the words on them: your name and address, every transaction with its day and amount, and the balances. Account and card numbers are taken out before. You are not asked again for later statements.")
                }
            } else {
                Button("Connect an assistant", systemImage: "sparkles") { isConnecting = true }
            }
        } footer: {
            Text(app.assistant.service == nil
                ? say("A PDF can be read by Claude, OpenAI or OpenCode with your own key. Without one, download the same statement as CSV, OFX or QFX.")
                : say("Saldima checks the answer. If the transactions do not add up to the closing balance to the cent, nothing is taken from that statement."))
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
            if model.canTurnAround { Toggle("Turn around", isOn: $model.isTurnedAround) }
            if !model.warnings.isEmpty {
                DisclosureGroup(say("\(count: model.warnings.count) lines left out")) {
                    ForEach(Array(model.warnings.enumerated()), id: \.offset) { Text($0.element).font(.saldimaNote) }
                }
            }
        } footer: {
            Text("Compare these with the statement. Some banks write purchases on a card as positive amounts.")
        }
    }
}
