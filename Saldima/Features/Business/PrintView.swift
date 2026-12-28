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
    @State private var showsOptions = false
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
                ToolbarItem(placement: .secondaryAction) { Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true } }
                ToolbarItem(placement: .secondaryAction) { Button("Your business", systemImage: "building.2") { showsOwn = true } }
                if model.document(id)?.notes.isEmpty == false {
                    ToolbarItem(placement: .secondaryAction) { Toggle("With its notes", systemImage: "note.text", isOn: $withNotes) }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let pdf, let title = wanted.page?.title {
                        PdfFile(data: pdf, name: title).link
                    }
                }
            }
        }
        .coveredWhenAway(app)
        .onAppear { if model.own.name.isEmpty { showsOwn = true } }
        .onChange(of: wanted, initial: true) {
            pdf = wanted.page.map { PagePrinter.pdf($0.html(isRightToLeft: wanted.isRightToLeft), isLetter: locale.measurementSystem == .us, isNarrow: $0.isNarrow) }
        }
        .sheet(isPresented: $showsOptions) { PageOptionsView(app: app, model: model) }
        .sheet(isPresented: $showsOwn) { OwnBusinessView(app: app, model: model) }
    }
}

/// Made only when somebody shares it, so that no copy lies about.
struct PdfFile: Transferable {
    let data: Data
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf, exporting: \.data)
            .suggestedFileName { $0.name.replacing("/", with: "-") + ".pdf" }
    }

    var link: some View {
        ShareLink(item: self, preview: SharePreview(name, image: Image(systemName: "doc.richtext"))) { Label("Share", systemImage: "square.and.arrow.up") }
    }
}

struct PdfView: UIViewRepresentable {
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
        private let margin: CGFloat

        init(isLetter: Bool, isNarrow: Bool) {
            // The rolls of most tills are 80 millimetres wide.
            let size = isNarrow ? CGSize(width: 226.8, height: 792) : isLetter ? CGSize(width: 612, height: 792) : CGSize(width: 595.2, height: 841.8)
            (paper, margin) = (CGRect(origin: .zero, size: size), isNarrow ? 12 : 48)
            super.init()
        }

        override var paperRect: CGRect { paper }
        override var printableRect: CGRect { paper.insetBy(dx: margin, dy: margin) }
    }

    static func pdf(_ html: String, isLetter: Bool, isNarrow: Bool = false) -> Data {
        let sheets = Sheets(isLetter: isLetter, isNarrow: isNarrow)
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

/// How invoices look on paper. It is kept with the book.
private struct PageOptionsView: View {
    let app: AppModel
    let model: BusinessModel
    @State private var page = PageChoices()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    Picker("Style", selection: $page.style) {
                        ForEach(PageChoices.Style.allCases) { Text(PrintedPage.title(of: $0)) }
                    }
                }
                Section {
                    DisclosureGroup("What is on it") {
                        ForEach(PageChoices.Part.allCases) { part in
                            Toggle(PrintedPage.title(of: part), isOn: Binding(get: { page.parts.contains(part) }, set: { isOn in
                                if isOn { page.parts.insert(part) } else { page.parts.remove(part) }
                            }))
                        }
                    }
                    DisclosureGroup("Words of your own") {
                        TextField("Instead of \u{201C}Invoice\u{201D}", text: $page.title)
                        TextField("Before your name, such as Pay to", text: $page.payable)
                        TextField("Before your contact, such as Questions to", text: $page.contact)
                        TextField("At the end, such as Thank you", text: $page.closing, axis: .vertical).lineLimit(1...5)
                    }
                } footer: {
                    Text("These are kept with your book, for every invoice.")
                }
                if page != PageChoices() { Section { Button("Reset the options") { page = PageChoices() } } }
            }
            .disabled(model.isWorking)
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { if await model.savePage(page) { dismiss() } } } }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear {
            model.problem = nil
            page = model.pageChoices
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
                    Text("This appears on the invoices you print or send, and is kept in your book.")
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
