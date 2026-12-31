// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// All pages of the help, and those with the words that somebody looks for.
struct HelpView: View {
    let help: HelpBook
    @State private var words = ""

    var body: some View {
        let isLooking = !words.trimmingCharacters(in: .whitespaces).isEmpty
        let found = help.pages(about: words)
        List {
            if isLooking {
                ForEach(found) { HelpRow(page: $0) }
            } else {
                ForEach(help.groups) { group in
                    Section(group.title) { ForEach(group.pages) { HelpRow(page: $0) } }
                }
            }
        }
        .overlay { if isLooking, found.isEmpty { ContentUnavailableView.search(text: words) } }
        .searchable(text: $words)
        .navigationTitle(Feature.help.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HelpRow: View {
    let page: HelpBook.Page

    var body: some View { NavigationLink(page.title, value: Route.helpPage(page.id)) }
}

struct HelpPageView: View {
    let app: AppModel
    let session: Session
    let page: HelpBook.Page
    @State private var opened: Feature?

    var body: some View {
        List {
            Section {
                ForEach(Array(page.blocks.enumerated()), id: \.offset) { BlockView(block: $0.element) }
                    .listRowSeparator(.hidden)
            }
            if let feature = page.feature {
                Section("Go there") { FeatureRow(session: session, feature: feature, opened: $opened) }
            }
            let related = session.help.related(to: page)
            if !related.isEmpty {
                Section("See also") { ForEach(related) { HelpRow(page: $0) } }
            }
        }
        .opensFeature($opened, app: app, session: session)
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct BlockView: View {
    let block: HelpBook.Block

    var body: some View {
        switch block {
        case .text(let line): text(line)
        case .steps(let lines):
            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(Array(lines.enumerated()), id: \.offset) { place, line in
                    marked(Text(place + 1, format: .number).font(.saldimaAmount).foregroundStyle(Color.saldimaAccent), line)
                }
            }
        case .points(let lines):
            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(Array(lines.enumerated()), id: \.offset) { marked(Text(verbatim: "\u{2022}").foregroundStyle(.secondary).accessibilityHidden(true), $0.element) }
            }
        case .tip(let line):
            marked(Image(systemName: "lightbulb").foregroundStyle(Color.saldimaAccent).accessibilityHidden(true), line)
        }
    }

    private func marked(_ mark: some View, _ line: HelpBook.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            mark
            text(line)
        }
        .accessibilityElement(children: .combine)
    }

    private func text(_ line: HelpBook.Line) -> some View {
        var whole = AttributedString()
        for part in line.parts {
            var piece = AttributedString(part.text)
            if part.isButton { piece.inlinePresentationIntent = .stronglyEmphasized }
            whole += piece
        }
        return Text(whole).font(.saldimaBody).fixedSize(horizontal: false, vertical: true)
    }
}

extension HelpBook {
    /// In the language of the app, or in English until there is a translation.
    static var ofThisApp: HelpBook {
        let languages = Bundle.main.preferredLocalizations.prefix(1) + ["en"]
        let file = languages.lazy.compactMap { Bundle.main.url(forResource: "Help-" + $0, withExtension: "txt") }.first
        return file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(HelpBook.init) ?? HelpBook()
    }
}
