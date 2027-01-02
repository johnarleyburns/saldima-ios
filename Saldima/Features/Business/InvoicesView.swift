// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Invoices to customers and bills from vendors. What belongs to one of them opens in a
/// sheet, so this works in any stack.
struct InvoicesView: View {
    private struct Shown: Identifiable {
        let id: Guid
    }

    let app: AppModel
    @Bindable var model: BusinessModel
    /// What to show first, for whoever chose it under More.
    @State var opening: Feature?
    @State private var shown: Shown?
    @State private var form: DocumentFormModel?
    @State private var importing: InvoiceImportModel?
    @State private var showsPartners = false
    @State private var showsDue = false
    @State private var showsTaxes = false
    @State private var showsTerms = false
    @State private var showsOwn = false
    @State private var showsJobs = false

    var body: some View {
        List {
            Picker("Kind", selection: $model.kind) {
                ForEach(model.kinds) { Text($0.pick(say("Invoices"), say("Bills"), say("Vouchers"))).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            if model.isKnown, model.isCash == nil {
                Section {
                    Button("When it is paid (cash basis)") { Task { await model.setCash(true) } }
                    Button("On its own date (accrual basis)") { Task { await model.setCash(false) } }
                } header: {
                    Text(model.kind.pick(
                        say("When does an invoice count as income?"), say("When does a bill count as an expense?"),
                        say("When does an expense voucher count as an expense?")))
                } footer: {
                    Text("Use what your tax return uses. It holds for invoices and bills, and can be changed later.")
                }
            }
            if let due = model.due {
                Section {
                    Button { showsDue = true } label: {
                        SaldimaRow(title: due.total, subtitle: due.late) { EmptyView() } trailing: {
                            Image(systemName: "chevron.forward").font(.saldimaSmall).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
            ForEach(model.sections) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in
                        Button { shown = Shown(id: row.id) } label: {
                            SaldimaRow(title: row.title, subtitle: row.subtitle) {
                                if row.isLate {
                                    Image(systemName: "exclamationmark.circle").foregroundStyle(Color.saldimaWarning).accessibilityHidden(true)
                                }
                            } trailing: {
                                Text(row.amount).font(.saldimaAmount)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !model.ahead.isEmpty {
                Section("Paid ahead") {
                    ForEach(model.ahead) { row in
                        LabeledContent(row.title) { Text(row.amount).font(.saldimaAmount) }
                    }
                }
            }
            if model.isKnown, model.sections.isEmpty {
                Section {
                    Button(newWord, action: start)
                    if model.kind != .voucher { Button("Import from a file") { importing = InvoiceImportModel(model) } }
                } footer: {
                    Text(model.kind.pick(
                        say("Write an invoice, see who still owes you, and record payments as they come in."),
                        say("Enter a bill when it arrives, see what is due, and record it when you pay."),
                        say("Enter what an employee spent for your business, and record it when you pay it back.")))
                }
            }
        }
        .overlay {
            if !model.isKnown {
                if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.load() } } else { ProgressView() }
            }
        }
        .navigationTitle("Invoices and bills")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add", systemImage: "plus") {
                    Button(newWord, systemImage: "doc.badge.plus", action: start)
                    if model.kind != .voucher {
                        Button("New credit note", systemImage: "arrow.uturn.backward") {
                            model.problem = nil
                            form = DocumentFormModel(model, isCreditNote: true)
                        }
                        Button("New expense voucher", systemImage: "person.text.rectangle") {
                            model.kind = .voucher
                            start()
                        }
                        Button("Import from a file", systemImage: "square.and.arrow.down") { importing = InvoiceImportModel(model) }
                    }
                    Divider()
                    Button(model.kind.pick(say("Customers"), say("Vendors"), say("Employees")), systemImage: "person.2") { showsPartners = true }
                    if model.kind != .voucher { Button("Jobs", systemImage: "hammer") { showsJobs = true } }
                    Button("Sales taxes", systemImage: "percent") { showsTaxes = true }
                    Button("Payment terms", systemImage: "calendar") { showsTerms = true }
                    Button("Your business", systemImage: "building.2") { showsOwn = true }
                    if let isCash = model.isCash {
                        Picker(model.kind == .invoice ? say("Counts as income") : say("Counts as an expense"), selection: Binding(
                            get: { isCash }, set: { new in Task { await model.setCash(new) } })
                        ) {
                            Text("When it is paid").tag(true)
                            Text("On its own date").tag(false)
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
        }
        .task {
            await model.load()
            open()
        }
        .refreshable { await model.load() }
        .sheet(item: $shown) { DocumentView(app: app, model: model, id: $0.id) }
        .sheet(item: $form) { DocumentFormView(app: app, model: $0) }
        .sheet(item: $importing) { InvoiceImportView(app: app, model: $0) }
        .sheet(isPresented: $showsDue) { DueView(app: app, model: model) }
        .sheet(isPresented: $showsPartners) { PartnersView(app: app, model: model) }
        .sheet(isPresented: $showsTaxes) { TaxesView(app: app, model: model) }
        .sheet(isPresented: $showsTerms) { TermsView(app: app, model: model) }
        .sheet(isPresented: $showsJobs) { JobsView(app: app, model: model) }
        .sheet(isPresented: $showsOwn) { OwnBusinessView(app: app, model: model) }
    }

    private func open() {
        guard let feature = opening else { return }
        opening = nil
        switch feature {
        case .customers: (model.kind, showsPartners) = (.invoice, true)
        case .vendors: (model.kind, showsPartners) = (.bill, true)
        case .employees: (model.kind, showsPartners) = (.voucher, true)
        case .jobs:
            if model.kind == .voucher { model.kind = .invoice }
            showsJobs = true
        case .salesTaxes: showsTaxes = true
        case .terms: showsTerms = true
        case .business: showsOwn = true
        case .importInvoices:
            if model.kind == .voucher { model.kind = .invoice }
            importing = InvoiceImportModel(model)
        default: break
        }
    }

    private var newWord: String { model.kind.pick(say("New invoice"), say("New bill"), say("New expense voucher")) }

    private func start() {
        model.problem = nil
        form = DocumentFormModel(model)
    }
}

/// How long it has been due, and who owes it. GnuCash calls this the aging.
private struct DueView: View {
    let app: AppModel
    let model: BusinessModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.ages) { age in
                        LabeledContent { Text(age.amount).font(.saldimaAmount) } label: { late(age.title, age.isLate) }
                    }
                }
                Section(model.kind.pick(say("Customers"), say("Vendors"), say("Employees"))) {
                    ForEach(model.debtors) { row in
                        NavigationLink {
                            ReportView(app: app, business: model, model: model.report(on: row.id))
                        } label: {
                            SaldimaRow(title: row.title, subtitle: row.subtitle) { EmptyView() } trailing: {
                                Text(row.amount).font(.saldimaAmount)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle("What is due")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
    }

    @ViewBuilder private func late(_ title: String, _ isLate: Bool) -> some View {
        if isLate { Text(title).foregroundStyle(Color.saldimaWarning) } else { Text(title) }
    }
}

/// One invoice or bill, and what can be done with it now.
struct DocumentView: View {
    let app: AppModel
    let model: BusinessModel
    let id: Guid
    @State private var form: DocumentFormModel?
    @State private var payment: PaymentFormModel?
    @State private var isPosting = false
    @State private var isPrinting = false
    @State private var asksToDelete = false
    @State private var asksForLink = false
    @State private var link = ""
    @State private var unwanted: Guid?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                if let one = model.document(id) { content(one) }
            }
            .disabled(model.isWorking)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if let one = model.document(id) { ToolbarItem(placement: .topBarTrailing) { more(one) } }
                if let one = model.document(id), one.canEdit {
                    ToolbarItem(placement: .primaryAction) {
                        // A pencil, so that the number of the invoice is not cut off.
                        Button("Edit", systemImage: "pencil") {
                            model.problem = nil
                            form = DocumentFormModel(model, editing: one)
                        }
                    }
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear { model.problem = nil }
        .sheet(item: $form) { DocumentFormView(app: app, model: $0) }
        .sheet(item: $payment) { PaymentFormView(app: app, model: $0) }
        .sheet(isPresented: $isPrinting) { PrintView(app: app, model: model, id: id) }
        .sheet(isPresented: $isPosting) {
            if let one = model.document(id) { PostView(app: app, model: model, document: one) }
        }
        .alert("Link to a web page", isPresented: $asksForLink) {
            TextField("https://", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Save") { Task { await model.link(id, to: link) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("An invoice or a contract that you keep online, for example.")
        }
    }

    private func more(_ one: BusinessModel.Document) -> some View {
        Menu("More", systemImage: "ellipsis") {
            Button("Copy", systemImage: "plus.square.on.square") {
                model.problem = nil
                form = DocumentFormModel(model, copying: one)
            }
            Button("Link to a web page", systemImage: "link") { (link, asksForLink) = (model.page(one)?.absoluteString ?? "", true) }
            if !one.link.isEmpty { Button("Remove the link", systemImage: "xmark") { Task { await model.link(id, to: "") } } }
        }
    }

    private var title: String {
        model.document(id).map { "\(BusinessModel.word($0, model.kind(of: id))) \($0.number)" } ?? ""
    }

    @ViewBuilder private func content(_ one: BusinessModel.Document) -> some View {
        let isInvoice = model.kind(of: id) == .invoice
        Section {
            LabeledContent(model.kind(of: id).pick(say("Customer"), say("Vendor"), say("Employee")), value: one.partnerName)
            if let name = model.chargeName(one) { LabeledContent("Charged to", value: name) }
            if let job = model.job(one.jobId) { LabeledContent("Job", value: job.name) }
            LabeledContent("Date", value: model.dayText(one.opened))
            if let posted = one.posted, posted != one.opened { LabeledContent("Posted", value: model.dayText(posted)) }
            if let due = one.due, !one.isCreditNote { LabeledContent("Due", value: model.dayText(due)) }
            if let terms = model.terms(one.termsId) { LabeledContent("Payment terms", value: terms.name) }
            if !one.reference.isEmpty { LabeledContent("Reference", value: one.reference) }
            if !one.notes.isEmpty { Text(one.notes) }
            if let page = model.page(one) {
                Link(page.host() ?? page.absoluteString, destination: page)
            } else if let file = model.linkedFile(one) {
                LabeledContent("Linked document", value: file)
            }
        }
        Section {
            ForEach(Array(one.lines.enumerated()), id: \.offset) { _, line in
                SaldimaRow(
                    title: line.text.isEmpty ? say("No description") : line.text,
                    subtitle: ([line.quantity == "1" ? nil : "\(line.quantity) \u{D7} \(line.price)", model.accountName(line.accountId)]
                        .compactMap(\.self) + model.extras(line) + (line.isByCard ? [say("Paid by card")] : [])).joined(separator: ", ")
                ) {
                    EmptyView()
                } trailing: {
                    Text(model.money(line.amount, one)).font(.saldimaAmount)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(Array(one.taxes.enumerated()), id: \.offset) { _, tax in
                LabeledContent(tax.account) { Text(model.money(tax.amount, one)).font(.saldimaAmount) }
            }
            if let card = one.card { LabeledContent("Paid by card") { Text(model.money(card, one)).font(.saldimaAmount) } }
            if let total = one.total {
                LabeledContent("Total") { Text(model.money(total, one)).font(.saldimaAmount) }.fontWeight(.semibold)
                if !one.lines.isEmpty { Button("Print or send") { isPrinting = true } }
            }
        } footer: {
            if let number = one.chargedOn {
                Text(say("A line of it is on invoice \(number). Take it off there before you change this."))
            } else if one.posted == nil, !one.canEdit {
                Text("This draft can only be changed in desktop GnuCash.")
            }
        }
        if one.posted != nil || !one.payments.isEmpty || model.canPay(one) { payments(one) }
        if one.posted == nil {
            Section {
                if model.canPost(one) { Button("Post\u{2026}") { isPosting = true } }
                if one.payments.isEmpty {
                    Button("Delete", role: .destructive) { asksToDelete = true }
                        .confirmationDialog(model.kind(of: id).pick(say("Delete this invoice?"), say("Delete this bill?"), say("Delete this expense voucher?")), isPresented: $asksToDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                Task {
                                    await model.delete(id)
                                    if model.document(id) == nil { dismiss() }
                                }
                            }
                        }
                }
            } footer: {
                Text(model.isCash == true && one.isCreditNote ? say("It counts once the money is given back, or once it is used for another one.")
                    : model.isCash == true
                    ? (isInvoice ? say("It counts as income once it is paid. Until then it is in no account.")
                        : say("It counts as an expense once it is paid. Until then it is in no account."))
                    : say("A draft is in no account yet."))
            }
        } else if one.payments.isEmpty {
            Section {
                Button("Turn back into a draft") { Task { await model.unpost(id) } }
            } footer: {
                Text("Takes it out of your accounts again, so that it can be changed.")
            }
        }
    }

    private func payments(_ one: BusinessModel.Document) -> some View {
        Section("Payments") {
            ForEach(one.payments) { paid in
                LabeledContent {
                    Text(model.money(paid.amount, one)).font(.saldimaAmount)
                } label: {
                    Text(model.dayText(paid.date))
                    Text(paid.account)
                }
                .swipeActions { Button("Take back") { unwanted = paid.id } }
                .contextMenu { Button("Take back", systemImage: "arrow.uturn.backward") { unwanted = paid.id } }
            }
            LabeledContent("Still open") { Text(model.openText(one)).font(.saldimaAmount) }
            let uses = model.uses(of: one)
            if !uses.isEmpty {
                Menu(model.kind(of: id) == .invoice ? say("Use it for an invoice") : say("Use it for a bill")) {
                    ForEach(uses) { other in
                        Button(say("\(other.number), \(model.money(other.open, one)) open")) { Task { await model.use(id, for: other.id) } }
                    }
                }
            }
            if let ahead = model.ahead(for: one) {
                Button(say("Use the \(ahead) that was paid ahead")) { Task { await model.useAhead(for: id) } }
            }
            if model.canPay(one) {
                Button(one.isCreditNote ? say("Record money given back") : say("Record a payment")) { payment = PaymentFormModel(one, model) }
            }
        }
        .confirmationDialog(
            "Take this payment back?", isPresented: Binding(get: { unwanted != nil }, set: { if !$0 { unwanted = nil } }),
            titleVisibility: .visible, presenting: unwanted
        ) { payment in
            Button("Take back") { Task { await model.takeBack(payment: payment) } }
        } message: { _ in
            Text(model.kind(of: id).pick(
                say("The invoice is open again. What came from your bank goes back to Review, and what was in your book before stays there."),
                say("The bill is open again. What came from your bank goes back to Review, and what was in your book before stays there."),
                say("The expense voucher is open again. What came from your bank goes back to Review, and what was in your book before stays there.")))
        }
    }
}

/// On which day it counts, and when it is due.
private struct PostView: View {
    let app: AppModel
    let model: BusinessModel
    let document: BusinessModel.Document
    @State private var day: Date
    @State private var due: Date
    @State private var holder: Guid?
    @State private var memo = ""
    @State private var isSeparate = false
    @Environment(\.dismiss) private var dismiss

    init(app: AppModel, model: BusinessModel, document: BusinessModel.Document) {
        self.app = app
        self.model = model
        self.document = document
        let days = model.postingDays(document)
        _day = State(initialValue: days.day)
        _due = State(initialValue: days.due)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    DatePicker("Date", selection: $day, displayedComponents: .date)
                    if let terms = model.terms(document.termsId) {
                        LabeledContent("Payment terms", value: terms.name)
                    } else if !document.isCreditNote, model.kind(of: document.id) != .voucher {
                        DatePicker("Due", selection: $due, in: day..., displayedComponents: .date)
                    }
                } footer: {
                    Text(document.isCreditNote ? (model.kind(of: document.id) == .invoice
                        ? say("The total is taken off your income on this date, and off what your customer owes you.")
                        : say("The total is taken off your expenses on this date, and off what you owe."))
                        : model.kind(of: document.id) == .invoice
                        ? say("The total counts as income on this date, and as money your customer owes you.")
                        : say("The total counts as an expense on this date, and as money you owe."))
                }
                Section {
                    let holders = model.holders(document)
                    if holders.count > 1 {
                        Picker("Account", selection: $holder) {
                            Text("The one used last").tag(Guid?.none)
                            ForEach(holders, id: \.id) { Text($0.name).tag(Guid?.some($0.id)) }
                        }
                    }
                    TextField("Memo", text: $memo)
                    if document.lines.count > 1 { Toggle("Keep each line separate", isOn: $isSeparate) }
                } footer: {
                    if document.lines.count > 1 { Text("Otherwise, lines with the same category are added up in your book.") }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle("Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") {
                        Task {
                            await model.post(document.id, on: day, due: due, account: holder, memo: memo, isSeparate: isSeparate)
                            if model.problem == nil { dismiss() }
                        }
                    }
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear { model.problem = nil }
    }
}

/// Customers or vendors.
/// What Find found: an invoice or a bill, or a customer, vendor or employee.
struct FoundBusinessView: View {
    let app: AppModel
    let model: BusinessModel
    let found: FindModel.Found

    var body: some View {
        Group {
            if found.isPartner, model.kind == found.kind, let partner = model.partners.first(where: { $0.id == found.id }) {
                PartnerView(app: app, model: model, id: partner.id, card: PartnerText(partner))
            } else if !found.isPartner, model.document(found.id) != nil {
                DocumentView(app: app, model: model, id: found.id)
            } else {
                ProgressView()
            }
        }
        .task {
            model.kind = found.kind
            await model.load()
        }
    }
}

private struct PartnersView: View {
    private struct Edited: Identifiable {
        let id: Guid
        var card: PartnerText
    }

    let app: AppModel
    let model: BusinessModel
    @State private var edited: Edited?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.partners) { partner in
                Button { edited = Edited(id: partner.id, card: PartnerText(partner)) } label: {
                    SaldimaRow(title: partner.card.name, subtitle: partner.card.email.isEmpty ? partner.number : partner.card.email) {
                        EmptyView()
                    } trailing: {
                        EmptyView()
                    }
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if model.partners.isEmpty {
                    ContentUnavailableView(
                        model.kind.pick(say("No customers yet"), say("No vendors yet"), say("No employees yet")), systemImage: "person.2",
                        description: Text(model.kind.pick(
                            say("They are added with their first invoice."), say("They are added with their first bill."),
                            say("They are added with their first expense voucher."))))
                }
            }
            .navigationTitle(model.kind.pick(say("Customers"), say("Vendors"), say("Employees")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
        .sheet(item: $edited) { PartnerView(app: app, model: model, id: $0.id, card: $0.card) }
    }
}

private struct PartnerView: View {
    let app: AppModel
    let model: BusinessModel
    let id: Guid
    @State var card: PartnerText
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Name", text: $card.name)
                    if model.kind != .voucher { TextField("Contact", text: $card.contact) }
                    TextField("Address", text: $card.address, axis: .vertical).lineLimit(1...4)
                    TextField("Phone", text: $card.phone).keyboardType(.phonePad)
                    TextField("Email", text: $card.email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    if model.kind == .voucher {
                        Picker("Card of the business", selection: $card.cardAccount) {
                            Text("None").tag(Guid?.none)
                            ForEach(model.cards, id: \.id) { Text($0.name).tag(Guid?.some($0.id)) }
                        }
                        LabeledContent("Rate") { TextField("None", text: $card.rate).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                        LabeledContent("Hours a day") { TextField("None", text: $card.hours).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    } else {
                        TextField("Notes", text: $card.notes, axis: .vertical)
                    }
                    if model.canChangeCurrency(id) {
                        Picker("Currency", selection: $card.currency) {
                            ForEach(model.currencies, id: \.self) { Text(model.name(ofCurrency: $0)).tag(String?.some($0)) }
                        }
                    } else if let currency = card.currency {
                        LabeledContent("Currency", value: model.name(ofCurrency: currency))
                    }
                    if !model.terms.isEmpty, model.kind != .voucher {
                        Picker("Payment terms", selection: $card.terms) {
                            Text("None").tag(Guid?.none)
                            ForEach(model.terms) { Text($0.name).tag(Guid?.some($0.id)) }
                        }
                    }
                }
                if model.kind != .voucher {
                    Section {
                        DisclosureGroup("More") {
                            TextField("Fax", text: $card.fax).keyboardType(.phonePad)
                            if model.kind == .invoice {
                                TextField("Ship to", text: $card.shipName)
                                TextField("Shipping address", text: $card.shipAddress, axis: .vertical).lineLimit(1...4)
                                LabeledContent("Usual discount, in percent") { TextField("0", text: $card.discount).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                                LabeledContent("Credit limit") { TextField("None", text: $card.creditLimit).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                            }
                            if !model.taxRates.isEmpty {
                                Picker("Usual sales tax", selection: $card.tax) {
                                    Text(model.usualTax.map(model.name) ?? say("None")).tag(Guid?.none)
                                    ForEach(model.taxRates.filter { $0.id != model.usualTax?.id || $0.id == card.tax }) { Text(model.name(of: $0)).tag(Guid?.some($0.id)) }
                                }
                                if card.tax == nil, model.usualTax != nil { Toggle("No sales tax", isOn: $card.isUntaxed) }
                                if card.tax != nil { Toggle("The price includes the tax", isOn: $card.includesTax) }
                            }
                        }
                    } footer: {
                        if model.kind == .invoice { Text("New invoices start with the usual discount and tax. The credit limit is for you to look up, and stops nothing.") }
                    }
                }
                Section {
                    NavigationLink("Invoices and payments") { ReportView(app: app, business: model, model: model.report(on: id)) }
                }
                Section {
                    Button("Delete", role: .destructive) { asksToDelete = true }
                        .confirmationDialog(say("Delete \(card.name)?"), isPresented: $asksToDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { finish { await model.deletePartner(id) } }
                        }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(model.kind.pick(say("Customer"), say("Vendor"), say("Employee")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { finish { await model.savePartner(id, card) } }.disabled(!card.isComplete)
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear { model.problem = nil }
    }

    private func finish(_ work: @escaping () async -> Void) {
        Task {
            await work()
            if model.problem == nil { dismiss() }
        }
    }
}
