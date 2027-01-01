// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WebKit

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// A report that came from a file.
struct FileReportView: View {
    let app: AppModel
    let session: Session
    @State var model: FileReportModel
    @State private var opened: Route?
    @State private var showsOptions = false
    @State private var showsText = false
    @State private var isPrinting = false

    var body: some View {
        Group {
            if let html = model.html {
                QuietPage(html: html) { link in opened = FileReportModel.account(in: link).map(Route.account) }.ignoresSafeArea(edges: .bottom)
            } else if let trouble = model.trouble {
                TroubleView(trouble: trouble) { await model.load() }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(model.report.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true }.disabled(model.choices.isEmpty) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Share", systemImage: "square.and.arrow.up") {
                    Button("PDF", systemImage: "doc.richtext") { isPrinting = true }.disabled(model.html == nil)
                    Button("Text of the file", systemImage: "doc.plaintext") { showsText = true }
                }
            }
        }
        .task(id: model.question) { await model.load() }
        .onChange(of: session.overview.changes) { Task { await model.load() } }
        .opens($opened, app: app, session: session)
        .sheet(isPresented: $showsOptions) { FileReportOptionsView(app: app, accounts: session.overview.overview?.accounts ?? [], model: model) }
        .sheet(isPresented: $showsText) { FileTextView(app: app, file: model.file) }
        .sheet(isPresented: $isPrinting) { ReportPrintView(app: app, business: session.business, name: model.report.name, html: { _, _ in model.html ?? "" }, isPage: true) }
    }
}

/// Everything that the file lets one choose, on the pages that it made up.
private struct FileReportOptionsView: View {
    let app: AppModel
    let accounts: [Overview.Account]
    let model: FileReportModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment

    var body: some View {
        NavigationStack {
            Form {
                ForEach(model.sections, id: \.self) { section in
                    Section(section) { ForEach(model.choices(in: section)) { row($0) } }
                }
                if model.isChanged { Section { Button("Reset the options") { model.reset() } } }
            }
            .roomyPickers()
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .coveredWhenAway(app)
    }

    @ViewBuilder private func row(_ choice: ReportChoice) -> some View {
        switch (choice.kind, choice.value) {
        case (.flag, .flag(let isOn)):
            Toggle(choice.name, isOn: Binding(get: { isOn }, set: { model.choose(.flag($0), for: choice) }))
        case (.text(let isLong), .text(let text)):
            LaterTextField(title: choice.name, text: text, isLong: isLong) { model.choose(.text($0), for: choice) }
        case (.number(let from, let to, let step), .number(let number)) where from < to:
            Stepper(value: Binding(get: { number }, set: { model.choose(.number($0), for: choice) }), in: from...to, step: step > 0 ? step : 1) {
                LabeledContent(choice.name) { Text(number, format: .number) }
            }
        case (.one(let named), .one(let key)):
            Picker(choice.name, selection: Binding(get: { key }, set: { model.choose(.one($0), for: choice) })) {
                ForEach(named, id: \.key) { Text($0.title).tag($0.key) }
            }
        case (.several(let named), .several(let keys)):
            DisclosureGroup(choice.name) {
                ForEach(named, id: \.key) { one in
                    Toggle(one.title, isOn: Binding(get: { keys.contains(one.key) }, set: { isOn in
                        model.choose(.several(named.map(\.key).filter { $0 == one.key ? isOn : keys.contains($0) }), for: choice)
                    }))
                }
            }
        case (.day, .day(let day)):
            let date = model.date(of: choice)
            Picker(choice.name, selection: Binding(get: { date == nil ? day : nil }, set: { name in
                if let name { model.choose(.day(name), for: choice) } else { model.choose(Date?.none, for: choice) }
            })) {
                ForEach(model.days(of: choice), id: \.self) { name in Text(name.map(FileReportModel.title) ?? say("Another day")).tag(name) }
            }
            if let date { DatePicker("Day", selection: Binding(get: { date }, set: { model.choose($0, for: choice) }), displayedComponents: .date) }
        case (.account(let types), .accounts(let chosen)):
            NavigationLink {
                ReportAccountView(accounts: some(types), chosen: Binding(get: { chosen.first }, set: { model.choose(.accounts($0.map { [$0] } ?? []), for: choice) }))
            } label: {
                LabeledContent(choice.name, value: accounts.first { $0.id == chosen.first }?.path ?? say("Choose"))
            }
        case (.accounts(let types), .accounts(let chosen)):
            NavigationLink {
                ReportAccountsView(accounts: some(types), chosen: Binding(get: { Set(chosen) }, set: { new in
                    model.choose(.accounts(accounts.map(\.id).filter { new?.contains($0) ?? false }), for: choice)
                }), hasUsual: false)
            } label: {
                LabeledContent(choice.name, value: "\(chosen.count)")
            }
        case (.color, .text(let hex)):
            ColorPicker(choice.name, selection: Binding(get: { FileReportModel.color(hex) }, set: { model.choose(.text(FileReportModel.text(of: $0)), for: choice) }).shown(in: environment), supportsOpacity: false)
        default: EmptyView()
        }
    }

    private func some(_ types: Set<String>) -> [Overview.Account] { types.isEmpty ? accounts : accounts.filter { types.contains($0.type) } }
}

/// Says what was typed when it is done, so that the page is not made anew for each letter.
private struct LaterTextField: View {
    let title: String
    let text: String
    let isLong: Bool
    let done: (String) -> Void
    @State private var typed: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: Binding(get: { typed ?? text }, set: { typed = $0 }), axis: isLong ? .vertical : .horizontal)
                .multilineTextAlignment(.trailing)
                .focused($isTyping)
        }
        .onChange(of: isTyping) { _, isTyping in if !isTyping { finish() } }
        .onDisappear { finish() }
    }

    private func finish() {
        if let typed { done(typed) }
        typed = nil
    }
}

/// A person can see what a file does before it is used.
private struct FileTextView: View {
    let app: AppModel
    let file: ReportFileCard
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: file.text)
                    .font(.saldimaCaption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.m)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .coveredWhenAway(app)
    }
}

/// A page that runs nothing, loads nothing and goes nowhere. A tap on a link is told and not followed.
private struct QuietPage: UIViewRepresentable {
    let html: String
    let onLink: (String) -> Void

    final class Watcher: NSObject, WKNavigationDelegate {
        var shown: String?
        var onLink: (String) -> Void = { _ in }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.navigationType == .other, action.request.url?.absoluteString == "about:blank" { return .allow }
            if action.navigationType == .linkActivated, let link = action.request.url?.absoluteString { onLink(link) }
            return .cancel
        }
    }

    func makeCoordinator() -> Watcher { Watcher() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        (view.navigationDelegate, view.isOpaque, view.backgroundColor, view.allowsLinkPreview) = (context.coordinator, false, .clear, false)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: nil)
    }
}
