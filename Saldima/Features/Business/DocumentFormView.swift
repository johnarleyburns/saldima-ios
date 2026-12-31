// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// A new invoice or bill, or one that is still a draft.
struct DocumentFormView: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    private struct Line: Identifiable {
        let id: Guid
    }

    let app: AppModel
    @Bindable var model: DocumentFormModel
    @State private var picking: Line?
    /// The line that a new sales tax is for.
    @State private var taxing: Line?
    @State private var tax: TaxFormModel?
    @State private var terms: TermsFormModel?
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
                    if model.partner == nil { TextField(model.kind.pick(say("Customer name"), say("Vendor name"), say("Employee name")), text: $model.newName) }
                    if !model.jobs.isEmpty {
                        Picker("Job", selection: $model.job) {
                            Text("None").tag(Guid?.none)
                            ForEach(model.jobs) { Text($0.name).tag(Guid?.some($0.id)) }
                        }
                    }
                    DatePicker("Date", selection: $model.opened, displayedComponents: .date)
                    if model.isCreditNote || model.kind == .voucher {
                        EmptyView()
                    } else if model.termsDue != nil {
                        LabeledContent("Due", value: model.dueText)
                    } else {
                        DatePicker("Due", selection: $model.due, in: model.opened..., displayedComponents: .date)
                    }
                }
                ForEach($model.lines) { line in
                    Section { fields(line) }
                }
                Section {
                    Button("Add a line") { model.addLine() }
                    if !model.costs.isEmpty { Button(say("Add costs for this customer (\(count: model.costs.count))")) { model.addCosts() } }
                    if let taxes = model.taxText { LabeledContent("Sales tax") { Text(taxes).font(.saldimaAmount) } }
                    if let total = model.total { LabeledContent("Total") { Text(total).font(.saldimaAmount) }.fontWeight(.semibold) }
                }
                Section {
                    DisclosureGroup("More") {
                        TextField(model.kind == .bill ? say("Number on the bill") : say("Number (the next one if empty)"), text: $model.number)
                        TextField("Reference", text: $model.reference)
                        TextField("Notes", text: $model.notes, axis: .vertical)
                        if model.partner == nil {
                            Picker("Currency", selection: $model.newCurrency) {
                                ForEach(model.currencies, id: \.self) { Text(model.name(ofCurrency: $0)).tag($0) }
                            }
                        }
                        if !model.chargeChoices.isEmpty {
                            Picker("Charge to a customer", selection: $model.chargeTo) {
                                Text("None").tag(Guid?.none)
                                ForEach(model.chargeChoices, id: \.id) { Text($0.name).tag(Guid?.some($0.id)) }
                            }
                        }
                        if !model.isCreditNote, model.kind != .voucher {
                            Picker("Payment terms", selection: $model.terms) {
                                Text("None").tag(Guid?.none)
                                ForEach(model.allTerms) { Text($0.name).tag(Guid?.some($0.id)) }
                            }
                            Button("New payment terms") { terms = model.newTerms() }
                        }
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
        .sheet(item: $terms) { new in TermsFormView(app: app, model: new) { model.terms = new.termsId } }
        .sheet(item: $tax) { new in
            TaxFormView(app: app, model: new) {
                if let place = model.lines.firstIndex(where: { $0.id == taxing?.id }) { model.lines[place].tax = new.taxId }
            }
        }
    }

    private var motion: Animation? { reducesMotion ? nil : .default }

    private var who: String { model.kind.pick(say("Customer"), say("Vendor"), say("Employee")) }

    private var title: String {
        if model.isCreditNote { return model.isNew ? say("New credit note") : say("Edit credit note") }
        if model.isNew { return model.kind.pick(say("New invoice"), say("New bill"), say("New expense voucher")) }
        return model.kind.pick(say("Edit invoice"), say("Edit bill"), say("Edit expense voucher"))
    }

    @ViewBuilder private func fields(_ line: Binding<DocumentFormLine>) -> some View {
        if line.wrappedValue.isShared {
            Text(line.wrappedValue.text.isEmpty ? say("No description") : line.wrappedValue.text)
            LabeledContent("Quantity", value: line.wrappedValue.quantity)
        } else {
            TextField("What it is for", text: line.text, axis: .vertical)
            LabeledContent("Quantity") {
                TextField("1", text: line.quantity).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
            }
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
        if let card = model.card { Toggle(say("Paid with \(card)"), isOn: line.isByCard) }
        if model.chargeTo != nil { Toggle("The customer pays for it", isOn: line.isCharged) }
        if !line.wrappedValue.isByCard { details(line) }
        if model.lines.count > 1 {
            let id = line.wrappedValue.id
            if model.canMove(id, by: -1) { Button("Move up", systemImage: "arrow.up") { withAnimation(motion) { model.move(id, by: -1) } } }
            if model.canMove(id, by: 1) { Button("Move down", systemImage: "arrow.down") { withAnimation(motion) { model.move(id, by: 1) } } }
            Button("Remove this line", role: .destructive) { model.lines.removeAll { $0.id == line.wrappedValue.id } }
        }
    }

    private func details(_ line: Binding<DocumentFormLine>) -> some View {
        DisclosureGroup {
            if model.kind == .invoice { discount(line) }
            Picker("Sales tax", selection: line.tax) {
                Text("None").tag(Guid?.none)
                ForEach(model.taxRates) { Text(model.name(of: $0)).tag(Guid?.some($0.id)) }
            }
            if line.wrappedValue.tax != nil {
                Toggle("The price includes the tax", isOn: line.isTaxIncluded)
            }
            Button("New sales tax") {
                taxing = Line(id: line.wrappedValue.id)
                tax = model.newTax()
            }
        } label: {
            let extras = model.extras(line.wrappedValue)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(model.kind == .invoice ? say("Discount and tax") : say("Sales tax"))
                if !extras.isEmpty { Text(extras).font(.saldimaCaption).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

extension DocumentFormView {
    @ViewBuilder private func discount(_ line: Binding<DocumentFormLine>) -> some View {
        LabeledContent("Discount") {
            HStack {
                TextField("0", text: line.discount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .accessibilityLabel("Discount")
                Picker("Discount in", selection: line.isPercent) {
                    Text(verbatim: "%").tag(true)
                    Text("Money").tag(false)
                }
                .labelsHidden()
            }
        }
        if !line.wrappedValue.discount.isEmpty, line.wrappedValue.tax != nil {
            Picker("Tax is on", selection: line.order) {
                Text("The price after the discount").tag(DiscountText.Order.beforeTax)
                Text("The full price").tag(DiscountText.Order.together)
                Text("The full price, and the discount on both").tag(DiscountText.Order.afterTax)
            }
        }
    }
}

/// A sales tax: what it is called, how much it is, and where it waits until it is paid.
struct TaxFormView: View {
    let app: AppModel
    @Bindable var model: TaxFormModel
    let done: () -> Void
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section { TextField("Name", text: $model.name) }
                ForEach($model.parts) { part in
                    Section {
                        LabeledContent("Rate") {
                            HStack {
                                TextField("0", text: part.amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                    .accessibilityLabel("Rate")
                                    .accessibilityIdentifier("rate")
                                Picker("Rate in", selection: part.isPercent) {
                                    Text(verbatim: "%").tag(true)
                                    Text("Money").tag(false)
                                }
                                .labelsHidden()
                            }
                        }
                        Picker("Account", selection: part.account) {
                            Text("Choose for me").tag(Guid?.none)
                            ForEach(model.accounts) { Text($0.name).tag(Guid?.some($0.id)) }
                        }
                        if model.parts.count > 1 {
                            Button("Remove this part", role: .destructive) { model.parts.removeAll { $0.id == part.wrappedValue.id } }
                        }
                    }
                }
                Section {
                    Button("Add a part") { model.addPart() }
                } footer: {
                    Text("What you collect waits in the account until you pay it to the state. Use parts when it goes to several places.")
                }
                if !model.isNew {
                    Section {
                        Button("Delete", role: .destructive) { asksToDelete = true }
                            .confirmationDialog("Delete this sales tax?", isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { Task { await model.delete() } }
                            }
                    } footer: {
                        Text("A new rate is for drafts and new invoices. What is posted stays as it is.")
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle("Sales tax")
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
        .onChange(of: model.isSaved) { _, isSaved in
            guard isSaved else { return }
            done()
            dismiss()
        }
    }
}

/// When something is to be paid.
struct TermsFormView: View {
    let app: AppModel
    @Bindable var model: TermsFormModel
    let done: () -> Void
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Name", text: $model.name)
                    Picker("Due", selection: $model.isDays) {
                        Text("After some days").tag(true)
                        Text("On a day of the next month").tag(false)
                    }
                    number(model.isDays ? say("Days") : say("Day of the month"), $model.days, id: "days")
                }
                Section {
                    DisclosureGroup("More") {
                        if !model.isDays { number(say("Last day that counts for the next month"), $model.cutoff, signed: true) }
                        number(say("Percent off for paying early"), $model.discount)
                        number(model.isDays ? say("Days to pay early") : say("Day to pay early"), $model.discountDays)
                    }
                } footer: {
                    Text(model.isDays
                        ? say("The discount is a note for you and your customer. The app takes nothing off by itself.")
                        : say("What is dated after that day is due a month later. 0 is the last day of the month. The discount is a note, and nothing is taken off by itself."))
                }
                if !model.isNew {
                    Section {
                        Button("Delete", role: .destructive) { asksToDelete = true }
                            .confirmationDialog("Delete these payment terms?", isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { Task { await model.delete() } }
                            }
                    } footer: {
                        Text("A change is for drafts and new invoices. What is posted stays as it is.")
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle("Payment terms")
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
        .onChange(of: model.isSaved) { _, isSaved in
            guard isSaved else { return }
            done()
            dismiss()
        }
    }

    private func number(_ title: String, _ text: Binding<String>, signed: Bool = false, id: String = "") -> some View {
        LabeledContent(title) {
            TextField("0", text: text).keyboardType(signed ? .numbersAndPunctuation : .decimalPad).multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
    }
}

/// All payment terms of the book.
struct TermsView: View {
    let app: AppModel
    let model: BusinessModel
    @State private var form: TermsFormModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.terms) { terms in
                    Button { open(terms) } label: {
                        SaldimaRow(title: terms.name, subtitle: model.detail(of: terms)) { EmptyView() } trailing: { EmptyView() }
                    }
                    .buttonStyle(.plain)
                }
                Button("New payment terms") { open(nil) }
            }
            .navigationTitle("Payment terms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
        .sheet(item: $form) { TermsFormView(app: app, model: $0) {} }
    }

    private func open(_ terms: PaymentTerms?) {
        model.problem = nil
        form = TermsFormModel(model, editing: terms)
    }
}

/// All sales taxes of the book.
struct TaxesView: View {
    let app: AppModel
    let model: BusinessModel
    @State private var form: TaxFormModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.taxRates) { rate in
                    Button(model.name(of: rate)) { open(rate) }.foregroundStyle(Color.primary)
                }
                Button("New sales tax") { open(nil) }
            }
            .navigationTitle("Sales taxes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
        .sheet(item: $form) { TaxFormView(app: app, model: $0) {} }
    }

    private func open(_ rate: TaxRate?) {
        model.problem = nil
        form = TaxFormModel(model, editing: rate)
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
                            TextField(AmountText.zero(in: model.document.currency), text: $model.amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        DatePicker("Date", selection: $model.date, displayedComponents: .date)
                        Picker(model.comesIn ? say("Paid into") : say("Paid from"), selection: $model.account) {
                            Text("Choose").tag(Guid?.none)
                            ForEach(model.accounts) { Text($0.name).tag(Guid?.some($0.id)) }
                        }
                        if let code = model.otherCurrency {
                            LabeledContent(say("Amount in \(code)")) {
                                TextField(model.suggestion, text: $model.paid).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            }
                            .task(id: model.rateKey) { await model.loadRate() }
                        }
                        if let rest = model.rest { Toggle(say("Keep \(rest) for the next one"), isOn: $model.keepsRest) }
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
                        ForEach(model.warnings, id: \.self) { Text($0).font(.saldimaNote) }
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
