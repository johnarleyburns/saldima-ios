// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

import SaldimaCore
import SaldimaPresentation

/// Everything of the open book in one zip file. Stands under Settings and under More.
struct CopyBookButton: View {
    let session: Session
    var symbol: String?
    @State private var copy: BookCopy?
    @State private var copyName = ""
    @State private var isCopying = false
    @State private var problem: String?

    var body: some View {
        Button { Task { await makeCopy() } } label: {
            HStack {
                NamedRow(title: Feature.copy.title, symbol: symbol)
                if isCopying {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isCopying)
        .announces(problem)
        .fileExporter(
            isPresented: Binding(get: { copy != nil }, set: { if !$0 { copy = nil } }),
            document: copy, contentType: .zip, defaultFilename: copyName
        ) { result in
            if case .failure = result { problem = say("The copy was not saved. Please try again.") }
        }
        if let problem { Text(problem).font(.saldimaNote).foregroundStyle(Color.saldimaProblem) }
    }

    private func makeCopy() async {
        isCopying = true
        problem = nil
        defer { isCopying = false }
        guard let made = await session.copyToKeep() else {
            return problem = say("The book could not be read. Please try again.")
        }
        copyName = made.name
        copy = BookCopy(data: made.data)
    }
}

/// Says what is wrong with the book before it changes anything.
struct CheckBookButton: View {
    var symbol: String?
    @State private var check: BookCheckModel

    init(session: Session, symbol: String? = nil) {
        self.symbol = symbol
        _check = State(initialValue: session.bookCheck())
    }

    var body: some View {
        Button { Task { await check.check() } } label: {
            HStack {
                NamedRow(title: Feature.check.title, symbol: symbol)
                if check.isWorking {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(check.isWorking)
        .announces(check.notice)
        .confirmationDialog(
            "Repair these entries?", isPresented: Binding(get: { !check.found.isEmpty }, set: { if !$0 { check.leave() } }), titleVisibility: .visible
        ) {
            Button("Repair") { Task { await check.repair() } }
        } message: {
            Text((check.found + [say("What is missing goes to Imbalance or Orphan, as in GnuCash. You can move it from there.")]).joined(separator: "\n"))
        }
        if let notice = check.notice { Text(notice).font(.saldimaNote).foregroundStyle(.secondary) }
    }
}

/// A name, and a symbol before it where the others have one.
struct NamedRow: View {
    let title: String
    var symbol: String?

    var body: some View {
        if let symbol {
            Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: symbol) }
        } else {
            Text(title)
        }
    }
}
