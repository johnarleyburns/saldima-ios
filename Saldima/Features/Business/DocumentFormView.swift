// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// A new invoice or bill, or one that is still a draft.
struct DocumentFormView: View {
    private struct Line: Identifiable {
        let id: Guid
    }

    let app: AppModel
    @Bindable var model: DocumentFormModel
    @State private var picking: Line?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    if !model.partners.isEmpty {
                        Picker(who, selection: $model.partner) {
                            Text("New").tag(Guid?.none)
                            ForEach(model.partners) { Text($0.card.name).tag(Guid?.some($0.id)) }
                        }
                    }
                    if model.partner == nil { TextField(model.kind == .invoice ? say("Customer name") : say("Vendor name"), text: $model.newName) }
                    DatePicker("Date", selection: $model.opened, displayedComponents: .date)
                    DatePicker("Due", selection: $model.due, in: model.opened..., displayedComponents: .date)
                }
                ForEach($model.lines) { line in
                    Section { fields(line) }
                }
                Section {
                    Button("Add a line") { model.addLine() }
                    if let total = model.total { LabeledContent("Total") { Text(total).font(.saldimaAmount) }.fontWeight(.semibold) }
                }
                Section {
                    DisclosureGroup("More") {
                        TextField(model.kind == .invoice ? say("Number (the next one if empty)") : say("Number on the bill"), text: $model.number)
                        TextField("Reference", text: $model.reference)
                        TextField("Notes", text: $model.notes, axis: .vertical)
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.isWorking) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await model.save() } }.disabled(!model.canSave)
                }
            }
        }
        .interactiveDismissDisabled()
        .announces(model.problem)
        .coveredWhenAway(app)
        .onChange(of: model.isSaved) { _, isSaved in if isSaved { dismiss() } }
        .sheet(item: $picking) { line in
            CategoryPicker(app: app, title: say("Category")) {
                model.categories(search: $0)
            } choose: { account in
                if let place = model.lines.firstIndex(where: { $0.id == line.id }) { model.lines[place].account = account }
            }
        }
    }

    private var who: String { model.kind == .invoice ? say("Customer") : say("Vendor") }

    private var title: String {
        if model.isNew { return model.kind == .invoice ? say("New invoice") : say("New bill") }
        return model.kind == .invoice ? say("Edit invoice") : say("Edit bill")
    }

    @ViewBuilder private func fields(_ line: Binding<DocumentFormLine>) -> some View {
        TextField("What it is for", text: line.text, axis: .vertical)
        LabeledContent("Quantity") {
            TextField("1", text: line.quantity).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
        LabeledContent("Price") {
            TextField(AmountText.zero, text: line.price).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
        }
        let name = model.accountName(line.wrappedValue.account)
        Button { picking = Line(id: line.wrappedValue.id) } label: {
            LabeledContent {
                Text(name ?? say("Choose")).foregroundStyle(name == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            } label: {
                Text("Category").foregroundStyle(Color.primary)
            }
        }
        if model.lines.count > 1 {
            Button("Remove this line", role: .destructive) { model.lines.removeAll { $0.id == line.wrappedValue.id } }
        }
    }
}

/// Money that came in for an invoice, or went out for a bill.
struct PaymentFormView: View {
    let app: AppModel
    @Bindable var model: PaymentFormModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                if !model.known.isEmpty {
                    Section {
                        ForEach(model.known) { item in
                            Button { model.existing = model.existing == item.id ? nil : item.id } label: {
                                SaldimaRow(title: model.title(item), subtitle: model.detail(item)) {
                                    Image(systemName: model.existing == item.id ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(model.existing == item.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                        .accessibilityHidden(true)
                                } trailing: {
                                    Text(model.amount(item)).font(.saldimaAmount)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(model.existing == item.id ? .isSelected : [])
                        }
                    } header: {
                        Text("Is it one of these?")
                    } footer: {
                        Text("They are in your book already. Choose the one that paid this, and nothing is counted twice.")
                    }
                }
                if model.existing == nil {
                    Section {
                        LabeledContent("Amount") {
                            TextField(AmountText.zero, text: $model.amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        DatePicker("Date", selection: $model.date, displayedComponents: .date)
                        Picker(model.kind == .invoice ? say("Paid into") : say("Paid from"), selection: $model.account) {
                            Text("Choose").tag(Guid?.none)
                            ForEach(model.accounts) { Text($0.name).tag(Guid?.some($0.id)) }
                        }
                    } footer: {
                        Text(say("\(model.open) is open. If this payment waits in Review, record it there instead."))
                    }
                    Section {
                        DisclosureGroup("More") {
                            TextField("Check number", text: $model.number)
                            TextField("Memo", text: $model.memo)
                        }
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle("Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await model.save() } }.disabled(!model.canSave)
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .task { await model.load() }
        .onChange(of: model.isSaved) { _, isSaved in if isSaved { dismiss() } }
    }
}

/// Invoices or bills from a CSV file.
struct InvoiceImportView: View {
    let app: AppModel
    @Bindable var model: InvoiceImportModel
    @State private var isPicking = false
    @State private var picksCategory = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let outcome = model.outcome {
                    Section { Label(outcome, systemImage: "checkmark.circle.fill") }
                } else {
                    Section {
                        Button(model.isRead ? say("Choose another file") : say("Choose a file")) { isPicking = true }
                    } footer: {
                        if !model.isRead {
                            Text("A CSV file with one row for each line, as desktop GnuCash imports it. With headings, the columns can be in any order: id, owner_name, date_opened, desc, quantity, price, account, due_date.")
                        }
                    }
                }
                if let problem = model.problem {
                    Section { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                }
                if model.isRead, model.outcome == nil {
                    choices
                    Section(say("\(count: model.usable) of \(count: model.rows.count) to add")) {
                        ForEach(model.rows) { row in
                            SaldimaRow(title: row.title, subtitle: row.summary) {
                                EmptyView()
                            } trailing: {
                                Text(row.amount).font(.saldimaAmount)
                            }
                            .foregroundStyle(row.isUsable ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .accessibilityElement(children: .combine)
                        }
                        ForEach(model.warnings, id: \.self) { Text($0).font(.callout) }
                    }
                }
            }
            .navigationTitle(model.kind == .invoice ? say("Import invoices") : say("Import bills"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: model.outcome == nil ? .cancellationAction : .confirmationAction) {
                    Button(model.outcome == nil ? say("Cancel") : say("Done")) { dismiss() }.disabled(model.isWorking)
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
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            Task { model.read(await BookFile.contents(of: url)) }
        }
        .sheet(isPresented: $picksCategory) {
            CategoryPicker(app: app, title: say("Category")) {
                model.categories(search: $0)
            } choose: {
                model.fallback = $0
            }
        }
        .task {
            #if DEBUG
            if TapTestBook.isWanted { model.read(TapTestBook.invoices) }
            #endif
        }
    }

    private var choices: some View {
        Section {
            if model.asksForDates {
                Picker("Dates", selection: Binding(get: { model.isDayFirst }, set: { model.setDayFirst($0) })) {
                    Text("Month first").tag(false)
                    Text("Day first").tag(true)
                }
            }
            if model.needsFallback {
                Button { picksCategory = true } label: {
                    LabeledContent {
                        Text(model.fallbackName ?? say("Choose"))
                            .foregroundStyle(model.fallback == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    } label: {
                        Text("Category").foregroundStyle(Color.primary)
                    }
                }
            }
            if !model.isCash { Toggle("Post them", isOn: $model.posts) }
        } footer: {
            Text((model.needsFallback ? say("The category is for lines whose own is not in your book.") + " " : "")
                + (model.isCash ? say("They count once they are paid.") : model.kind == .invoice
                    ? say("Posted invoices count as income on their date. If you report income only when you are paid, leave this off.")
                    : say("Posted bills count as expenses on their date. If you report expenses only when you pay, leave this off.")))
        }
    }
}
