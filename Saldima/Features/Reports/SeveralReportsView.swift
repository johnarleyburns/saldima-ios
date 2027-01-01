// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Several reports below each other. Each one opens by its name, where its days and options are.
struct SeveralReportsView: View {
    let app: AppModel
    let session: Session
    @State private var model: SeveralReportsModel
    @State private var opened: Route?
    @State private var isChanging = false
    @State private var isPrinting = false

    init(app: AppModel, session: Session, page: SavedReport) {
        (self.app, self.session) = (app, session)
        _model = State(initialValue: session.several(page))
    }

    var body: some View {
        List {
            ForEach(model.parts) { part in
                Section {
                    NavigationLink {
                        ReportView(app: app, session: session, model: part.model)
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(part.model.title).fontWeight(.semibold)
                            Text(part.model.covers).font(.saldimaCaption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityAddTraits(.isHeader)
                    content(of: part.model)
                } footer: {
                    if part.model.isKnown, let caveat = part.model.caveat { Text(caveat) }
                }
            }
            if let problem = model.problem { Text(problem).foregroundStyle(Color.saldimaProblem) }
        }
        .navigationTitle(model.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Options", systemImage: "slider.horizontal.3") { isChanging = true } }
            ToolbarItem(placement: .topBarTrailing) { Button("PDF", systemImage: "square.and.arrow.up") { isPrinting = true }.disabled(!model.isKnown) }
        }
        // Also after one of them was open.
        .onAppear { Task { await model.keepChanges() } }
        .opens($opened, app: app, session: session)
        .sheet(isPresented: $isChanging) { SeveralReportsForm(app: app, model: model) }
        .sheet(isPresented: $isPrinting) { ReportPrintView(app: app, business: session.business, name: model.name, html: { model.html(isRightToLeft: $0, paper: $1) }, drawn: model.parts.map(\.model)) }
        .onChange(of: session.overview.changes) { Task { for part in model.parts { await part.model.load() } } }
    }

    @ViewBuilder private func content(of report: ReportModel) -> some View {
        Group {
            if report.isKnown {
                if let picture = report.picture { ReportChart(picture: picture, title: report.title) }
                if let nothing = report.nothingToDraw { Text(nothing).foregroundStyle(.secondary) }
                ReportTable(model: report, overview: session.overview, opened: $opened)
            } else if let trouble = report.trouble {
                TroubleView(trouble: trouble) { await report.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity).task(id: report.question) { await report.load() }
            }
        }
    }
}

/// Which reports are on the page, in which order, and its name.
struct SeveralReportsForm: View {
    let app: AppModel
    @Bindable var model: SeveralReportsModel
    @State private var isAdding = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Name", text: $model.name) }
                Section {
                    ForEach(model.parts) { Text($0.model.title) }
                        .onDelete { model.remove($0) }
                        .onMove { model.move($0, to: $1) }
                    // A link does nothing while a list can be put in order.
                    Button("Add a report", systemImage: "plus") { isAdding = true }.disabled(model.isFull)
                } header: {
                    Text("Reports")
                } footer: {
                    if let problem = model.problem {
                        Text(problem).foregroundStyle(Color.saldimaProblem)
                    } else {
                        Text("On the page, touch the name of a report to choose its days and options.")
                    }
                }
            }
            .environment(\.editMode, .constant(model.parts.isEmpty ? .inactive : .active))
            .navigationDestination(isPresented: $isAdding) { AddedReportView(model: model) }
            .navigationTitle("Several on one page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.discard()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { if await model.save() { dismiss() } } }.disabled(!model.canSave) }
            }
        }
        .coveredWhenAway(app)
        .interactiveDismissDisabled()
    }
}

/// Touching one puts it on the page and goes back.
private struct AddedReportView: View {
    let model: SeveralReportsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if !model.saved.isEmpty {
                Section("Saved") {
                    ForEach(model.saved) { saved in choice(saved.name) { model.add(saved) } }
                }
            }
            ForEach(ReportModel.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.reports) { report in choice(ReportModel.title(of: report)) { model.add(report) } }
                }
            }
        }
        .navigationTitle("Add a report")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, add: @escaping () -> Void) -> some View {
        Button {
            add()
            dismiss()
        } label: {
            Text(title).foregroundStyle(Color.primary)
        }
    }
}
