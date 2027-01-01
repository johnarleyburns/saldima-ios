// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// A report that somebody wrote for GnuCash, in a file ending in .scm. It gets a copy of the book to read, and what
/// it makes is a page. It can reach no file, no network and nothing else of the phone.
public struct ReportFile: Sendable, Equatable {
    public struct Report: Identifiable, Equatable, Sendable {
        public let name: String
        /// What the file calls it when nobody else reads. Its name when it has none.
        public let id: String
        public let tip: String
        public var choices: [ReportChoice]
    }

    /// In the words of the language, for whoever wrote the file.
    public struct Page: Equatable, Sendable {
        /// Everything that can be chosen, as it is on this page.
        public let choices: [ReportChoice]
        public let html: String
    }

    public struct Trouble: Error, Equatable, Sendable {
        public let message: String
        /// It was stopped because it did not come to an end.
        public let isEndless: Bool
        /// Another file that it needs, or a module that is in one.
        public var lacks: String?
    }

    public let text: String
    /// Other files that it may need, by their names.
    public let others: [String: String]
    public init(text: String, others: [String: String] = [:]) { (self.text, self.others) = (text, others) }

    /// All reports of the file, with what can be chosen about each.
    func reports(_ book: SchemeBook, _ locale: Locale, limit: Int = 200_000_000) throws -> [Report] {
        try telling {
            let (machine, desk) = try machine(book, locale, limit)
            let options = SchemeOptions(desk: desk, machine: machine)
            return try found(machine).map { one in
                Report(name: one.name, id: one.id, tip: one.tip, choices: shown(try base(one, machine), options))
            }
        }
    }

    /// The page of one, as HTML that needs nothing from anywhere.
    func page(_ id: String, _ choices: [String: ReportChoice.Value], _ book: SchemeBook, _ locale: Locale, limit: Int = 200_000_000) throws -> Page {
        try telling {
            let (machine, desk) = try machine(book, locale, limit)
            guard let one = try found(machine).first(where: { $0.id == id }) else { throw SchemeError(key: "misc-error", message: "No such report: \(id)") }
            let base = try base(one, machine), options = SchemeOptions(desk: desk, machine: machine)
            for option in base.options { if let value = choices[option.section + "/" + option.title] { options.set(option, to: value) } }
            let all = shown(base, options)
            guard let make = machine.value(of: "%make-report") else { throw SchemeError(key: "misc-error", message: "report") }
            let made = try machine.call(one.renderer, [machine.call(make, [.text(one.name), .thing(base)])])
            if case .string(let text) = made { return Page(choices: all, html: Self.whole(text.text, "", one.name)) }
            guard let document = SchemeLibrary.maybe(made, SchemeDocument.self) else { throw SchemeError.wrongType("renderer", made) }
            return try Page(choices: all, html: Self.whole(SchemePainter().body(document), document.styleText, document.title.isEmpty ? one.name : document.title))
        }
    }

    private func shown(_ base: SchemeOptionBase, _ options: SchemeOptions) -> [ReportChoice] { base.sorted.filter { $0.kind != .hidden }.map(options.choice) }

    private struct Found {
        let name: String
        let id: String
        let tip: String
        let generator: SchemeValue
        let renderer: SchemeValue
    }

    private func telling<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) throws -> Value {
        do { return try DeepStack.run(work) } catch let error as SchemeError { throw Trouble(message: error.message, isEndless: error.isFinal, lacks: error.key == Self.lacking ? error.message : nil) }
    }

    private func machine(_ book: SchemeBook, _ locale: Locale, _ limit: Int) throws -> (SchemeMachine, SchemeDesk) {
        let machine = try SchemeMachine(), desk = try SchemeDesk(book, locale)
        try SchemeLibrary(desk: desk, machine: machine).add()
        machine.limit = machine.steps + limit
        let missing = addOthers(to: machine)
        do { _ = try machine.run(text) } catch let error as SchemeError where error.key == "unbound-variable" && !missing.names.isEmpty {
            // It may well be in the file that is not there.
            throw SchemeError(key: Self.lacking, message: missing.names.joined(separator: ", "))
        }
        return (machine, desk)
    }

    private static let lacking = "%lacking"
    private final class Missing { var names: [String] = [] }

    /// `load` and `use-modules` find what is in another file that was added, each one once.
    private func addOthers(to machine: SchemeMachine) -> Missing {
        let others = others, missing = Missing()
        var done: Set<String> = []
        func take(_ name: String, _ text: String, _ machine: SchemeMachine) throws {
            guard done.insert(name).inserted else { return }
            let depth = machine.value(of: "%elsewhere") ?? .int(0)
            machine.define("%elsewhere", .int(1))
            defer { machine.define("%elsewhere", depth) }
            _ = try machine.run(text)
        }
        machine.define("%load-file", 1, 1) { values, machine in
            let name = values[0].displayed
            guard let text = others[name] else { throw SchemeError(key: Self.lacking, message: name) }
            try take(name, text, machine)
            return .unspecified
        }
        machine.define("%file-text", 1, 1) { values, _ in
            let name = values[0].displayed
            guard let text = others[name] else { throw SchemeError(key: Self.lacking, message: name) }
            return .text(text)
        }
        machine.define("%need-module", 1, 1) { values, machine in
            // "(gnucash reports util)", or that with a choice of its names.
            let words = (values[0].array?.first?.array ?? values[0].array ?? []).map(\.displayed), whole = "(" + words.joined(separator: " ") + ")"
            guard let last = words.last, !["srfi", "ice-9", "rnrs", "scheme", "oop"].contains(words[0]) else { return .bool(true) }
            let found = others.keys.sorted().first { Self.module(of: others[$0] ?? "") == whole } ?? (others[last + ".scm"] == nil ? nil : last + ".scm")
            if let found, let text = others[found] { try take(found, text, machine) } else if !Self.known.contains(words.dropFirst().first ?? "") || words.count > 3 { missing.names.append(whole) }
            return .bool(true)
        }
        return missing
    }

    /// What GnuCash itself has, of which the library knows all that it can.
    private static let known: Set<String> = ["engine", "app-utils", "core-utils", "gnc-module", "main", "utilities", "gettext", "html", "printf", "gnome-utils", "report", "options", "json", "string", "locale"]

    private static func module(of text: String) -> String? {
        guard let start = text.range(of: "(define-module"), let open = text[start.upperBound...].firstIndex(of: "("), let close = text[open...].firstIndex(of: ")") else { return nil }
        return "(" + text[text.index(after: open)..<close].split(whereSeparator: \.isWhitespace).joined(separator: " ") + ")"
    }

    private func found(_ machine: SchemeMachine) throws -> [Found] {
        (machine.value(of: "%reports")?.array ?? []).compactMap { one in
            guard let parts = one.array, parts.count == 5, parts[2].isProcedure else { return nil }
            let name = parts[0].isTrue ? parts[0].displayed : "?"
            return Found(name: name, id: parts[3].isTrue ? parts[3].displayed : name, tip: parts[4].isTrue ? parts[4].displayed : "", generator: parts[1], renderer: parts[2])
        }
    }

    private func base(_ one: Found, _ machine: SchemeMachine) throws -> SchemeOptionBase {
        let base = SchemeLibrary.maybe(try machine.call(one.generator, []), SchemeOptionBase.self) ?? SchemeOptionBase()
        // Every report has a name that can be changed.
        if base.find("General", "Report name") == nil {
            base.put(SchemeOption("General", "Report name", "0a", "", .text(lines: false), .text(one.name)))
        }
        return base
    }

    private static func whole(_ body: String, _ style: String, _ title: String) -> String {
        """
        <!DOCTYPE html>
        <html dir="auto"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(title.replacing("&", with: "&amp;").replacing("<", with: "&lt;"))</title>
        <style>
        :root { color-scheme: light dark; }
        body { font: -apple-system-body; background: transparent; margin: 16px; }
        table { border-collapse: collapse; margin: 0 0 16px; }
        tr { background: transparent; }
        th { text-align: start; }
        td, th { vertical-align: top; }
        .number-cell, .total-number-cell, .number-header { text-align: end; font-variant-numeric: tabular-nums; white-space: nowrap; }
        .total-number-cell, .total-label-cell { font-weight: 600; }
        .column-heading-center, .centered-label-cell { text-align: center; }
        .column-heading-right { text-align: end; }
        .neg { color: #c5221f; }
        a { color: #1f7a5c; }
        svg { max-width: 640px; width: 100%; height: auto; font-size: 11px; }
        svg text { fill: currentColor; }
        .legend i { display: inline-block; width: 10px; height: 10px; border-radius: 2px; }
        @media (prefers-color-scheme: dark) { .neg { color: #ff8a80; } a { color: #6fcfae; } }
        \(style.replacing("</", with: ""))
        </style></head><body>\(body)</body></html>
        """
    }
}

extension BookStore {
    /// What a file has in it, for this book. `today` is "2026-01-31".
    public nonisolated func reports(in file: ReportFile, today: String, locale: Locale) async throws -> [ReportFile.Report] {
        try await file.reports(schemeBook(today: today, for: file), locale)
    }

    public nonisolated func page(of id: String, in file: ReportFile, _ choices: [String: ReportChoice.Value], today: String, locale: Locale) async throws -> ReportFile.Page {
        try await file.page(id, choices, schemeBook(today: today, for: file), locale)
    }

    private func schemeBook(today: String, for file: ReportFile) throws -> SchemeBook {
        // Plans are only worked out for a file that asks for them.
        try schemeBook(now: SchemeDates.neutral(SchemeDates.time(today) ?? 0), showsPlans: ([file.text] + file.others.values).contains { $0.contains("instantiate-cashflow") })
    }
}
