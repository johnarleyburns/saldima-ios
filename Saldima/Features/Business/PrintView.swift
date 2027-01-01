// SPDX-License-Identifier: AGPL-3.0-only
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit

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
            pdf = wanted.page.map { page in
                let logo = page.logo.flatMap(UIImage.init).map { image in
                    PagePrinter.Logo(image: image, height: CGFloat(page.logoHeight), place: page.isNarrow ? 0.5 : wanted.isRightToLeft ? 1 : 0)
                }
                return PagePrinter.pdf(page.html(isRightToLeft: wanted.isRightToLeft), isLetter: locale.measurementSystem == .us, isNarrow: page.isNarrow, logo: logo)
            }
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

    /// A picture at the top of the first page. In the HTML it would come too late to be printed.
    struct Logo {
        let image: UIImage
        let height: CGFloat
        /// 0 is left, 1 is right.
        let place: CGFloat
    }

    /// The picture of a report, with a title. It stands on a page of its own, before the numbers.
    struct Chart {
        let title: String
        let covers: String
        let view: AnyView
    }

    private static let chartHeight: CGFloat = 300

    private static func draw(_ charts: [Chart], in context: UIGraphicsPDFRendererContext, _ room: CGRect) {
        let onePage = max(1, Int(room.height / chartHeight))
        for (index, chart) in charts.enumerated() {
            if index.isMultiple(of: onePage) { context.beginPage() }
            let content = VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(chart.title).font(.saldimaTitle)
                Text(chart.covers).font(.saldimaCaption).foregroundStyle(.secondary)
                chart.view
            }
            .frame(width: room.width, height: chartHeight - Spacing.m, alignment: .top)
            .environment(\.colorScheme, .light)
            .dynamicTypeSize(.medium)
            // As lines and letters, and not as dots.
            ImageRenderer(content: content).render { size, drawChart in
                let page = context.cgContext
                page.saveGState()
                page.translateBy(x: room.minX, y: room.minY + CGFloat(index % onePage) * chartHeight + size.height)
                page.scaleBy(x: 1, y: -1)
                drawChart(page)
                page.restoreGState()
            }
        }
    }

    static func pdf(_ html: String, isLetter: Bool, isNarrow: Bool = false, logo: Logo? = nil, charts: [Chart] = []) -> Data {
        let sheets = Sheets(isLetter: isLetter, isNarrow: isNarrow)
        sheets.addPrintFormatter(UIMarkupTextPrintFormatter(markupText: html), startingAtPageAt: 0)
        return pdf(sheets, logo, charts)
    }

    /// As a page of the web, because the pictures in it are only printed from there. Nothing in it runs, loads or leads anywhere.
    static func pdf(ofPage html: String, isLetter: Bool) async -> Data {
        let sheets = Sheets(isLetter: isLetter, isNarrow: false), loading = PageLoading(), configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: CGRect(origin: .zero, size: sheets.printableRect.size), configuration: configuration)
        (page.navigationDelegate, page.overrideUserInterfaceStyle) = (loading, .light)
        await loading.load(html, into: page)
        sheets.addPrintFormatter(page.viewPrintFormatter(), startingAtPageAt: 0)
        return pdf(sheets, nil, [])
    }

    private static func pdf(_ sheets: Sheets, _ logo: Logo?, _ charts: [Chart]) -> Data {
        UIGraphicsPDFRenderer(bounds: sheets.paperRect).pdfData { context in
            draw(charts, in: context, sheets.printableRect)
            sheets.prepare(forDrawingPages: NSRange(location: 0, length: sheets.numberOfPages))
            for page in 0..<sheets.numberOfPages {
                context.beginPage()
                sheets.drawPage(at: page, in: sheets.paperRect)
                if page == 0, let logo, logo.image.size.width > 0, logo.image.size.height > 0 {
                    let room = sheets.printableRect, scale = min(logo.height / logo.image.size.height, room.width / logo.image.size.width)
                    let size = CGSize(width: logo.image.size.width * scale, height: logo.image.size.height * scale)
                    logo.image.draw(in: CGRect(origin: CGPoint(x: room.minX + (room.width - size.width) * logo.place, y: room.minY), size: size))
                }
            }
        }
    }
}

/// Waits until a page is there.
@MainActor
private final class PageLoading: NSObject, WKNavigationDelegate {
    private var waiting: CheckedContinuation<Void, Never>?

    func load(_ html: String, into page: WKWebView) async {
        await withCheckedContinuation { waiting in
            self.waiting = waiting
            page.loadHTMLString(html, baseURL: nil)
        }
    }

    private func done() {
        waiting?.resume()
        waiting = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.navigationType == .other && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { done() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { done() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { done() }
}

/// How invoices look on paper. It is kept with the book.
private struct PageOptionsView: View {
    let app: AppModel
    let model: BusinessModel
    @State private var page = PageChoices()
    @State private var picked: PhotosPickerItem?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    private var more: Binding<PageExtras> { Binding(get: { page.more ?? .init() }, set: { page.more = $0 == .init() ? nil : $0 }) }

    /// How reports look is chosen elsewhere, and stays.
    private var usual: PageChoices {
        var usual = PageChoices()
        usual.reports = page.reports
        return usual
    }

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
                    Picker("Letters", selection: more.font) {
                        Text("Without serifs").tag(ReportLook.Font.usual)
                        Text("With serifs").tag(ReportLook.Font.serif)
                    }
                    Picker("Color", selection: more.color) {
                        ForEach(ReportLook.Color.allCases, id: \.self) { Text(ReportPaper.title(of: $0)) }
                    }
                    if page.style != .receipt { Toggle("Customer on the right", isOn: more.isTurned) }
                }
                Section {
                    if let logo = page.logo.flatMap(UIImage.init) {
                        Image(uiImage: logo).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 80).accessibilityLabel("Logo")
                        Picker("Size of the logo", selection: Binding(get: { page.logoHeight ?? PrintedPage.logoHeights[1] }, set: { page.logoHeight = $0 })) {
                            Text("Small").tag(PrintedPage.logoHeights[0])
                            Text("Medium").tag(PrintedPage.logoHeights[1])
                            Text("Large").tag(PrintedPage.logoHeights[2])
                        }
                        Button("Remove the logo", role: .destructive) { (page.logo, page.logoHeight) = (nil, nil) }
                    } else {
                        PhotosPicker(selection: $picked, matching: .images) { Label("Choose a logo", systemImage: "photo") }
                    }
                }
                Section {
                    DisclosureGroup("What is on it") {
                        ForEach(PageChoices.Part.allCases) { part in
                            Toggle(PrintedPage.title(of: part), isOn: Binding(get: { page.parts.contains(part) }, set: { isOn in
                                if isOn { page.parts.insert(part) } else { page.parts.remove(part) }
                            }))
                        }
                        if page.parts.contains(.discount) { Toggle("What the discount takes off", isOn: more.showsTakenOff) }
                        Toggle("The day it was printed", isOn: more.saysDay)
                    }
                    DisclosureGroup("Headings of your own") {
                        ForEach(PageExtras.Word.allCases) { word in
                            LabeledContent(PrintedPage.title(of: word)) {
                                TextField(PrintedPage.title(of: word), text: Binding(get: { page.more?.words[word.rawValue] ?? "" }, set: { more.words.wrappedValue[word.rawValue] = $0 }))
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                    DisclosureGroup("Words of your own") {
                        TextField("Instead of \u{201C}Invoice\u{201D}", text: $page.title)
                        TextField("Before your name, such as Pay to", text: $page.payable)
                        TextField("Before your contact, such as Questions to", text: $page.contact)
                        TextField("Once it is paid, such as Payment received", text: more.received)
                        TextField("At the end, such as Thank you", text: $page.closing, axis: .vertical).lineLimit(1...5)
                    }
                } footer: {
                    Text("These are kept with your book, for every invoice.")
                }
                if page != usual { Section { Button("Reset the options") { page = usual } } }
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
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                page.logo = data.flatMap(UIImage.init).flatMap(Self.small)
                failed = page.logo == nil
            }
        }
        .alert("That photo could not be used", isPresented: $failed) { Button("OK") {} }
        .onAppear {
            model.problem = nil
            page = model.pageChoices
        }
    }

    /// Large enough for paper, small enough for the book's backup.
    private static func small(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 900 / longest), size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        // PNG keeps what is see-through. A photo is much smaller as JPEG.
        guard let png = drawn.pngData(), png.count <= 500_000 else { return drawn.jpegData(compressionQuality: 0.85) }
        return png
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
                    NavigationLink("Numbers, dates and sales tax") { BusinessRulesView(model: model, rules: model.rules) }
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
