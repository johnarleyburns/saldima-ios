// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// The jobs for customers, or those that vendors do.
struct JobsView: View {
    let app: AppModel
    let model: BusinessModel
    @State private var edited: JobCard?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.jobs) { job in
                    Button { open(job) } label: {
                        SaldimaRow(title: job.name, subtitle: detail(job)) { EmptyView() } trailing: { EmptyView() }
                    }
                    .buttonStyle(.plain)
                }
                Section {
                    if let new = model.newJob() { Button("New job") { open(new) } }
                } footer: {
                    Text(model.kind == .invoice
                        ? say("A job keeps the invoices for one piece of work together. First add its customer, with an invoice.")
                        : say("A job keeps the bills for one piece of work together. First add its vendor, with a bill."))
                }
            }
            .navigationTitle("Jobs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
        .sheet(item: $edited) { JobFormView(app: app, model: model, job: $0) }
    }

    private func detail(_ job: JobCard) -> String {
        let name = model.partnerName(job.partnerId)
        guard !job.isActive else { return name }
        let done = say("Done", about: "a job")
        return "\(name), \(done)"
    }

    private func open(_ job: JobCard) {
        model.problem = nil
        edited = job
        edited?.rate = AmountText.typed(job.rate)
    }
}

private struct JobFormView: View {
    let app: AppModel
    let model: BusinessModel
    @State var job: JobCard
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    private var isNew: Bool { !model.jobs.contains { $0.id == job.id } }

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Name", text: $job.name)
                    Picker(model.kind == .invoice ? say("Customer") : say("Vendor"), selection: $job.partnerId) {
                        ForEach(model.partners.filter { $0.isActive || $0.id == job.partnerId }) { Text($0.card.name).tag($0.id) }
                    }
                    TextField("Reference", text: $job.reference)
                    LabeledContent("Rate") { TextField("None", text: $job.rate).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    if !isNew { Toggle("Can be chosen for new ones", isOn: $job.isActive) }
                }
                if !isNew {
                    Section {
                        NavigationLink("Invoices and payments") { ReportView(app: app, business: model, model: model.report(on: job)) }
                    }
                    Section {
                        Button("Delete", role: .destructive) { asksToDelete = true }
                            .confirmationDialog("Delete this job?", isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { Task { if await model.deleteJob(job.id) { dismiss() } } }
                            }
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(isNew ? say("New job") : say("Job"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.saveJob(job) { dismiss() } } }
                        .disabled(job.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
    }
}
