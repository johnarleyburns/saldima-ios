// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// How reports look on paper. It is kept with the book, for all of them.
struct ReportLookView: View {
    let app: AppModel
    let business: BusinessModel
    @State private var look = ReportLook()
    @State private var showsOwn = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = business.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    Picker("Letters", selection: $look.font) {
                        Text("Without serifs").tag(ReportLook.Font.usual)
                        Text("With serifs").tag(ReportLook.Font.serif)
                    }
                    Picker("Color", selection: $look.color) {
                        ForEach(ReportLook.Color.allCases, id: \.self) { Text(ReportPaper.title(of: $0)) }
                    }
                    Toggle("Shade every other line", isOn: $look.hasStripes)
                }
                Section {
                    Toggle("Your business at the top", isOn: $look.hasBusiness)
                    if look.hasBusiness { Button("Your business") { showsOwn = true } }
                    if business.pageChoices.logo != nil { Toggle("Your logo", isOn: $look.hasLogo) }
                    TextField("Prepared by", text: $look.madeBy)
                    TextField("Prepared for", text: $look.madeFor)
                }
                Section {
                    TextField("Below the report", text: $look.closing, axis: .vertical).lineLimit(1...5)
                    Toggle("The day it was printed", isOn: $look.saysDay)
                } footer: {
                    Text("These are kept with your book, for every report.")
                }
                if look != ReportLook() { Section { Button("Reset the options") { look = ReportLook() } } }
            }
            .disabled(business.isWorking)
            .navigationTitle("Look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { if await business.saveLook(look) { dismiss() } } } }
            }
        }
        .announces(business.problem)
        .coveredWhenAway(app)
        .sheet(isPresented: $showsOwn) { OwnBusinessView(app: app, model: business) }
        .onAppear {
            business.problem = nil
            look = business.pageChoices.reports ?? .init()
        }
    }
}
