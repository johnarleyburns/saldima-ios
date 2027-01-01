// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// The whole balance sheet or income statement. Every account opens.
struct StatementView: View {
    let session: Session
    @State private var model: StatementModel
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(session: Session, kind: StatementModel.Kind) {
        self.session = session
        _model = State(initialValue: session.statement(kind))
    }

    private var motion: Animation? { reducesMotion ? nil : .default }

    var body: some View {
        List {
            Section { period }
            if model.isKnown {
                ForEach(model.sections) { section in
                    Section(section.title) {
                        ForEach(section.rows) { row in
                            AccountRowView(row: row) { withAnimation(motion) { model.turn(row.id) } }
                        }
                        if let earnings = section.earnings { line(earnings) }
                        if let gains = section.gains { line(gains) }
                        line(section.total).fontWeight(.semibold)
                    }
                }
                Section {
                    ForEach(model.results) { line($0).fontWeight(.semibold) }
                } footer: {
                    if let caveat = model.caveat { Text(caveat) }
                }
                Section { NavigationLink("Print or export", value: Route.report(model.kind == .income ? .incomeStatement : .balanceSheet)) }
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(model.title)
        // In some languages the large one would be cut off.
        .navigationBarTitleDisplayMode(model.title.count > 21 ? .inline : .automatic)
        .navigationSubtitle(model.covers)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("View options", systemImage: "ellipsis") {
                    Button("Expand all", systemImage: "chevron.down") { withAnimation(motion) { model.turnAll(open: true) } }
                    Button("Collapse all", systemImage: "chevron.right") { withAnimation(motion) { model.turnAll(open: false) } }
                }
            }
        }
        .task(id: model.question) { await model.load() }
        .onChange(of: session.overview.changes) { Task { await model.load() } }
    }

    @ViewBuilder private var period: some View {
        Picker(model.kind == .income ? say("Period") : say("As of"), selection: Binding(
            get: { model.period }, set: { model.choose($0) }
        )) {
            ForEach(model.periods) { Text(model.name(of: $0)).tag($0) }
        }
        if model.period == .custom {
            if model.kind == .income {
                DatePicker("From", selection: $model.pickedFrom, displayedComponents: .date)
            }
            DatePicker(model.kind == .income ? say("To") : say("Day"), selection: $model.pickedTo, displayedComponents: .date)
        }
    }

    private func line(_ line: OverviewModel.Line) -> some View {
        SaldimaRow(title: line.name, titleFont: .saldimaRowTitle) {
            EmptyView()
        } trailing: {
            Text(line.amount).font(.saldimaRowAmount).fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.spoken)
    }
}
