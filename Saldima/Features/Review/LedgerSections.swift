// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// A file with several accounts, categories or shares: where each of its names goes.
struct LedgerSections: View {
    let model: ImportModel

    var body: some View {
        let places = model.places, counts = model.ledgerCounts
        ForEach([TakeLedger.Place.Kind.account, .shares, .category, .unplaced], id: \.self) { kind in
            let some = places.filter { $0.kind == kind }
            if !some.isEmpty {
                Section {
                    if kind == .category, some.count > 8 {
                        DisclosureGroup("Categories") { ForEach(some) { row($0) } }
                    } else {
                        ForEach(some) { row($0) }
                    }
                } header: {
                    if kind != .category || some.count <= 8, let title = Self.title(of: kind) { Text(title) }
                }
            }
        }
        Section {
            LabeledContent("New", value: counts.new, format: .number)
            if counts.known > 0 { Text(counts.known == 1 ? say("1 came before") : say("\(count: counts.known) came before")).foregroundStyle(.secondary) }
            if !model.hasStatement, !model.warnings.isEmpty {
                DisclosureGroup(say("\(count: model.warnings.count) lines left out")) {
                    ForEach(Array(model.warnings.enumerated()), id: \.offset) { Text($0.element).font(.saldimaNote) }
                }
            }
        } footer: {
            Text("These go straight into your book, with their categories.")
        }
    }

    private static func title(of kind: TakeLedger.Place.Kind) -> String? {
        switch kind {
        case .account: say("Accounts")
        case .category: say("Categories")
        case .shares: say("Shares and funds")
        case .unplaced: nil
        }
    }

    private func row(_ place: TakeLedger.Place) -> some View {
        Picker(model.title(of: place), selection: Binding(get: { place.target }, set: { new in Task { await model.choose(new, for: place) } })) {
            if place.target == nil { Text("Choose").tag(TakeLedger.Target?.none) }
            Text("New account").tag(TakeLedger.Target?.some(.init(accountId: nil)))
            ForEach(model.choices(for: place)) { Text($0.name).tag(TakeLedger.Target?.some(.init(accountId: $0.id))) }
        }
        .pickerStyle(.navigationLink)
        .disabled(model.isWorking)
    }
}

/// What the columns of a table are. It is open when the file does not say it.
struct ColumnsSection: View {
    let model: ImportModel
    @State private var date: Int?
    @State private var text: Int?
    @State private var amount: Int?
    @State private var out: Int?
    @State private var into: Int?
    @State private var isOpen = false

    var body: some View {
        Section {
            DisclosureGroup("Columns", isExpanded: $isOpen) {
                row(say("Date"), $date)
                row(say("Description"), $text)
                row(say("Amount"), $amount)
                if amount == nil {
                    row(say("Money out"), $out)
                    row(say("Money in"), $into)
                }
            }
        } footer: {
            if model.needsColumns { Text("Say which column is which. Either one amount, or money out and money in.") }
        }
        .onAppear(perform: start)
        .onChange(of: model.columnTitles) { start() }
        .onChange(of: [date, text, amount, out, into]) { choose() }
    }

    private func start() {
        let map = model.columnMap
        (date, text, amount, out, into) = (map?.dateIndex, map?.descriptionIndex, map?.valueIndex, map?.outflowIndex, map?.inflowIndex)
        isOpen = model.needsColumns
    }

    private func choose() {
        guard let date, let text, amount != nil || out != nil || into != nil else { return }
        let map = CsvColumnMap(
            dateIndex: date, descriptionIndex: text, valueIndex: amount, outflowIndex: amount == nil ? out : nil, inflowIndex: amount == nil ? into : nil,
            categoryIndex: model.columnMap?.categoryIndex, referenceIndex: model.columnMap?.referenceIndex)
        guard map != model.columnMap else { return }
        Task { await model.choose(columns: map) }
    }

    private func row(_ title: String, _ column: Binding<Int?>) -> some View {
        Picker(title, selection: column) {
            Text("None").tag(Int?.none)
            ForEach(Array(model.columnTitles.enumerated()), id: \.offset) { Text(verbatim: $0.element).tag(Int?.some($0.offset)) }
        }
    }
}
