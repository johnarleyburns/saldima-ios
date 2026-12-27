// SPDX-License-Identifier: AGPL-3.0-only
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// An invoice or bill as a PDF, seen before it goes anywhere. The share sheet prints it too.
struct PrintView: View {
    let app: AppModel
    let model: BusinessModel
    let id: Guid
    @State private var withNotes = false
    @State private var showsOwn = false
    @State private var pdf: Data?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutDirection) private var direction
    @Environment(\.locale) private var locale

    private struct Wanted: Equatable {
        let page: PrintedPage?
        let isRightToLeft: Bool
    }

    var body: some View {
        let wanted = Wanted(page: model.page(for: id, withNotes: withNotes), isRightToLeft: direction == .rightToLeft)
        NavigationStack {
            Group {
                if let pdf { PdfView(pdf: pdf).ignoresSafeArea(edges: .bottom) } else { ProgressView() }
            }
            .navigationTitle("Print or send")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .secondaryAction) { Button("Your business", systemImage: "building.2") { showsOwn = true } }
                if model.document(id)?.notes.isEmpty == false {
                    ToolbarItem(placement: .secondaryAction) { Toggle("With its notes", systemImage: "note.text", isOn: $withNotes) }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let pdf, let title = wanted.page?.title {
                        ShareLink(item: PdfFile(data: pdf, name: title), preview: SharePreview(title, image: Image(systemName: "doc.richtext"))) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
        .coveredWhenAway(app)
        .onAppear { if model.own.name.isEmpty { showsOwn = true } }
        .onChange(of: wanted, initial: true) {
            pdf = wanted.page.map { PagePrinter.pdf($0.html(isRightToLeft: wanted.isRightToLeft), isLetter: locale.measurementSystem == .us) }
        }
        .sheet(isPresented: $showsOwn) { OwnBusinessView(app: app, model: model) }
    }
}

/// Made only when somebody shares it, so that no copy lies about.
private struct PdfFile: Transferable {
    let data: Data
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf, exporting: \.data)
            .suggestedFileName { $0.name.replacing("/", with: "-") + ".pdf" }
    }
}

private struct PdfView: UIViewRepresentable {
    let pdf: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.dataRepresentation() != pdf { view.document = PDFDocument(data: pdf) }
        view.autoScales = true
    }
}

/// Lays HTML out on sheets of paper.
@MainActor
enum PagePrinter {
    private final class Sheets: UIPrintPageRenderer {
        private let paper: CGRect

        init(isLetter: Bool) {
            paper = CGRect(origin: .zero, size: isLetter ? CGSize(width: 612, height: 792) : CGSize(width: 595.2, height: 841.8))
            super.init()
        }

        override var paperRect: CGRect { paper }
        override var printableRect: CGRect { paper.insetBy(dx: 48, dy: 48) }
    }

    static func pdf(_ html: String, isLetter: Bool) -> Data {
        let sheets = Sheets(isLetter: isLetter)
        sheets.addPrintFormatter(UIMarkupTextPrintFormatter(markupText: html), startingAtPageAt: 0)
        return UIGraphicsPDFRenderer(bounds: sheets.paperRect).pdfData { context in
            sheets.prepare(forDrawingPages: NSRange(location: 0, length: sheets.numberOfPages))
            for page in 0..<sheets.numberOfPages {
                context.beginPage()
                sheets.drawPage(at: page, in: sheets.paperRect)
            }
        }
    }
}

/// What stands on every invoice about whoever sends it. GnuCash has it under the properties of the book.
struct OwnBusinessView: View {
    let app: AppModel
    let model: BusinessModel
    @State private var card = BusinessCard()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    TextField("Name", text: $card.name)
                    TextField("Address", text: $card.address, axis: .vertical).lineLimit(1...5)
                    TextField("Phone", text: $card.phone).keyboardType(.phonePad)
                    TextField("Email", text: $card.email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    TextField("Website", text: $card.website).keyboardType(.URL).textInputAutocapitalization(.never)
                    TextField("Tax number", text: $card.taxNumber)
                } footer: {
                    Text("It stands on the invoices that you print or send, and is kept in your book.")
                }
                Section {
                    DisclosureGroup("More") {
                        TextField("Contact", text: $card.contact)
                        TextField("Fax", text: $card.fax).keyboardType(.phonePad)
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle("Your business")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.saveOwn(card) { dismiss() } } }
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear {
            model.problem = nil
            card = model.own
        }
    }
}
