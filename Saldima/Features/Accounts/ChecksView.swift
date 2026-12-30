// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Payments that are printed on checks. One that was chosen before is shown at once.
struct ChecksView: View {
    let app: AppModel
    @Bindable var model: CheckModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if !model.isKnown {
                    if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.load() } } else { ProgressView() }
                } else if model.checks.isEmpty {
                    ContentUnavailableView("No payments", systemImage: "banknote", description: Text("A check pays money out of a bank account."))
                } else if model.isSingle {
                    CheckSheets(app: app, model: model)
                } else {
                    list
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .coveredWhenAway(app)
        .task { await model.load() }
    }

    private var list: some View {
        List(model.checks) { check in
            Button { model.turn(check.id) } label: {
                SaldimaRow(title: model.title(check), subtitle: model.detail(check)) {
                    Image(systemName: model.picked.contains(check.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint)
                } trailing: {
                    Text(model.amount(check)).font(.saldimaRowAmount)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.picked.contains(check.id) ? .isSelected : [])
        }
        .navigationTitle("Print checks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                NavigationLink("Next") { CheckSheets(app: app, model: model) }.disabled(model.picked.isEmpty)
            }
        }
    }
}

/// What the printer gets.
private struct CheckSheets: View {
    let app: AppModel
    let model: CheckModel
    @State private var pdf: Data?
    @State private var showsOptions = false
    @Environment(\.locale) private var locale

    private struct Wanted: Equatable {
        let sheets: [[CheckText]]
        let layout: CheckLayout
        let right: Double
        let down: Double
    }

    var body: some View {
        let wanted = Wanted(sheets: model.sheets, layout: model.layout, right: model.choices.right, down: model.choices.down)
        Group {
            if let pdf { PdfView(pdf: pdf).ignoresSafeArea(edges: .bottom) } else { ProgressView() }
        }
        .navigationTitle("Print check")
        .navigationSubtitle(model.layout.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true } }
            ToolbarItem(placement: .primaryAction) { if let pdf { PdfFile(data: pdf, name: model.fileName).link } }
        }
        .onChange(of: wanted, initial: true) {
            pdf = CheckPrinter.pdf(wanted.sheets, on: wanted.layout, right: wanted.right, down: wanted.down, isLetter: locale.measurementSystem == .us)
        }
        .sheet(isPresented: $showsOptions, onDismiss: { Task { await model.keep() } }) { CheckOptionsView(app: app, model: model) }
    }
}

@MainActor
private enum CheckPrinter {
    static func pdf(_ sheets: [[CheckText]], on layout: CheckLayout, right: Double, down: Double, isLetter: Bool) -> Data {
        let paper = CGRect(origin: .zero, size: isLetter ? CGSize(width: 612, height: 792) : CGSize(width: 595.2, height: 841.8))
        return UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            for sheet in sheets {
                context.beginPage()
                context.cgContext.translateBy(x: layout.moveX + right, y: layout.moveY + down)
                context.cgContext.rotate(by: layout.rotation * .pi / 180)
                for text in sheet { draw(text, in: context.cgContext) }
            }
        }
    }

    private static func draw(_ text: CheckText, in context: CGContext) {
        let look: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: text.size)], high = UIFont.systemFont(ofSize: text.size).lineHeight
        var top = text.y - high * Double(text.lines.count), widest = 0.0
        context.saveGState()
        if let width = text.width { context.clip(to: CGRect(x: text.x, y: text.y - (text.height ?? high), width: width, height: text.height ?? high)) }
        for line in text.lines {
            let wide = (line as NSString).size(withAttributes: look).width, room = (text.width ?? wide) - wide
            widest = max(widest, wide)
            let x = switch text.alignment { case .left: text.x; case .center: text.x + room / 2; case .right: text.x + room }
            (line as NSString).draw(at: CGPoint(x: x, y: top), withAttributes: look)
            top += high
        }
        context.restoreGState()
        guard let below = text.below else { return }
        let small: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 8)]
        (below as NSString).draw(at: CGPoint(x: text.x + (widest - (below as NSString).size(withAttributes: small).width) / 2, y: text.y), withAttributes: small)
    }
}

private struct CheckOptionsView: View {
    let app: AppModel
    @Bindable var model: CheckModel
    @State private var takesFile = false
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                Section {
                    Picker("Layout", selection: $model.choices.layout) { ForEach(model.layouts) { Text($0.title).tag($0.id) } }
                    if !model.places.isEmpty {
                        Picker("First check", selection: $model.choices.place) { ForEach(Array(model.places.enumerated()), id: \.offset) { Text($1).tag($0) } }
                    }
                    Picker("Date", selection: $model.choices.dates) { ForEach(CheckChoices.DateStyle.allCases, id: \.self) { Text(model.name(of: $0)).tag($0) } }
                    if model.choices.dates == .pattern {
                        LabeledContent("Pattern") { TextField("%m/%d/%Y", text: $model.choices.pattern).multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    }
                }
                .roomyPickers()
                if model.asksForAddress {
                    Section("Address") { TextField("Address", text: $model.address, axis: .vertical).lineLimit(3...6) }
                }
                Section {
                    LengthField(title: say("To the right"), points: $model.choices.right)
                    LengthField(title: say("Down"), points: $model.choices.down)
                } header: {
                    Text("Move everything")
                } footer: {
                    Text("Print on plain paper first and hold it against a check. Set the printer to 100%, not to fit the page.")
                }
                Section {
                    if model.isOwn {
                        NavigationLink("Change the layout") { CheckLayoutView(model: model, layout: model.layout) }
                        ShareLink(item: CheckFile(text: model.layout.file, name: model.layout.title), preview: SharePreview(model.layout.title, image: Image(systemName: "doc.text"))) {
                            Text("Save for GnuCash")
                        }
                        Button("Delete the layout", role: .destructive) { asksToDelete = true }
                            .confirmationDialog("Delete the layout?", isPresented: $asksToDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { model.deleteOwn() }
                            }
                    } else {
                        Button("Make a layout of your own") { model.makeOwn() }
                    }
                    Button("Add a check format from GnuCash") { takesFile = true }
                }
            }
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
        .announces(model.problem)
        .fileImporter(isPresented: $takesFile, allowedContentTypes: [UTType(filenameExtension: "chk") ?? .data, .data]) { result in
            guard case .success(let url) = result else { return }
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            if let file = try? Data(contentsOf: url) { model.takeIn(file) }
        }
    }
}

private struct CheckFile: Transferable {
    let text: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { Data($0.text.utf8) }.suggestedFileName { $0.name.replacing("/", with: "-") + ".chk" }
    }
}

/// A length on paper, in inches or millimetres.
private struct LengthField: View {
    let title: String
    @Binding var points: Double
    @Environment(\.locale) private var locale

    var body: some View {
        let isInches = locale.measurementSystem == .us, unit = isInches ? 72 : 72 / 25.4
        LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                TextField("0", value: Binding(get: { points / unit }, set: { points = min(max($0, -100), 1000) * unit }), format: .number.precision(.fractionLength(0...3)))
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                Text(isInches ? say("in") : say("mm")).foregroundStyle(.secondary)
            }
        }
    }
}

/// Every item of a layout, and where its lower left corner is.
private struct CheckLayoutView: View {
    let model: CheckModel
    @State var layout: CheckLayout

    var body: some View {
        Form {
            Section {
                LabeledContent("Name") { TextField("Name", text: $layout.title).multilineTextAlignment(.trailing) }
                LabeledContent("Text size") { TextField("Text size", value: $layout.size, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                Picker("Turned", selection: $layout.rotation) { ForEach([0.0, 90, 180, 270], id: \.self) { Text(verbatim: "\(Int($0))\u{B0}").tag($0) } }
                LengthField(title: say("To the right"), points: $layout.moveX)
                LengthField(title: say("Down"), points: $layout.moveY)
            }
            ForEach(layout.items.indices, id: \.self) { index in
                Section {
                    if layout.items[index].kind == .text { TextField("Text", text: $layout.items[index].text) }
                    LengthField(title: say("From the left"), points: $layout.items[index].x)
                    LengthField(title: say("From the top"), points: $layout.items[index].y)
                    Button("Remove", role: .destructive) { layout.items.remove(at: index) }.disabled(layout.items.count < 2)
                } header: {
                    Text(CheckModel.title(of: layout.items[index].kind))
                }
            }
            Section {
                Menu("Add an item") {
                    ForEach(CheckLayout.Kind.allCases, id: \.self) { kind in Button(CheckModel.title(of: kind)) { layout.items.append(.init(kind, 72, 72)) } }
                }
            } footer: {
                Text("The place is that of the lower left corner of the text, measured from the top left corner of the check.")
            }
        }
        .navigationTitle(layout.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: layout) { model.change(layout) }
    }
}
