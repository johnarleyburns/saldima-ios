// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The files with reports in Scheme that belong to the book.
@MainActor
@Observable
public final class ReportFilesModel {
    public private(set) var files: [ReportFileCard] = []
    public var problem: String?
    private let tools: any ToolCaller

    public init(tools: any ToolCaller) { self.tools = tools }

    public func load() async { await run { try await $0.call(ListReportFiles()).files } }

    /// `name` is that of the file.
    public func add(_ data: Data, named name: String) async { await add([(name, data)]) }

    /// Files that may need each other.
    public func add(_ files: [(name: String, data: Data)]) async {
        // Old files are often in Latin-1.
        let read = files.compactMap { file in
            file.data.isEmpty ? nil : (String(data: file.data, encoding: .utf8) ?? String(data: file.data, encoding: .isoLatin1)).map { AddReportFiles.File(name: file.name, text: $0) }
        }
        guard !read.isEmpty, read.count == files.count else { return problem = say("This file cannot be read.") }
        await run { try await $0.call(AddReportFiles(files: read)).files }
    }

    public func delete(_ file: ReportFileCard) async { await run { try await $0.call(DeleteReportFile(id: file.id)).files } }

    private func run(_ work: (any ToolCaller) async throws -> [ReportFileCard]) async {
        do { (files, problem) = (try await work(tools), nil) } catch {
            if let found = LoadTrouble(error) { if case .refused(let words) = found { problem = words } else { problem = found.short } }
        }
    }
}

/// One report of a file, as a page.
@MainActor
@Observable
public final class FileReportModel: Identifiable {
    public let file: ReportFileCard
    public let report: ReportFileCard.Report
    public private(set) var html: String?
    public private(set) var trouble: LoadTrouble?
    /// Those that the app can show.
    public private(set) var choices: [ReportChoice] = []
    private var chosen: [String: ReportChoice.Value]
    /// What the book already knows about.
    private var kept: [String: ReportChoice.Value]
    private let tools: any ToolCaller
    private let clock: any Clock
    private let when: WhenText

    init(_ file: ReportFileCard, _ report: ReportFileCard.Report, tools: any ToolCaller, clock: any Clock, when: WhenText) {
        (self.file, self.report, self.tools, self.clock, self.when) = (file, report, tools, clock, when)
        (kept, chosen) = (file.chosen[report.id] ?? [:], file.chosen[report.id] ?? [:])
    }

    /// The pages of the options, each once.
    public var sections: [String] { choices.map(\.section).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    public func choices(in section: String) -> [ReportChoice] { choices.filter { $0.section == section } }
    public var isChanged: Bool { !chosen.isEmpty }
    /// Changes with every choice, so that the page is made again.
    public var question: Int { chosen.hashValue }

    public func load() async {
        do {
            let asked = chosen
            let found = asked == kept
                ? try await tools.call(GetFileReport(file: file.id, report: report.id)) : try await tools.call(ChooseFileReport(file: file.id, report: report.id, chosen: asked))
            (html, trouble, kept) = (found.html, nil, asked)
            choices = found.choices.filter { if case .size = $0.kind { false } else { $0.kind != .hidden } }
        } catch {
            if let found = LoadTrouble(error) { (html, trouble) = (nil, found) }
        }
    }

    public func choose(_ value: ReportChoice.Value, for choice: ReportChoice) {
        guard choice.value != value, let place = choices.firstIndex(where: { $0.id == choice.id }) else { return }
        choices[place].value = value
        chosen[choice.id] = value
    }

    public func reset() { chosen = [:] }

    // MARK: Days

    public static let days = [
        "today", "start-this-month", "end-this-month", "start-prev-month", "end-prev-month", "start-current-quarter", "end-current-quarter", "start-prev-quarter", "end-prev-quarter",
        "start-cal-year", "end-cal-year", "start-prev-year", "end-prev-year",
    ]

    /// The names that a day can be chosen by. Nil in place of a name is a day of one's own.
    public func days(of choice: ReportChoice) -> [String?] {
        guard case .day(let given) = choice.kind else { return [] }
        var names: [String] = given ?? Self.days
        if case .day(let now) = choice.value, Day(now) == nil, !names.contains(now) { names.append(now) }
        return names.map(Optional.some) + (given == nil ? [nil] : [])
    }

    public static func title(ofDay name: String) -> String {
        switch name {
        case "today": say("Today")
        case "start-this-month": say("Start of this month")
        case "end-this-month": say("End of this month")
        case "start-prev-month": say("Start of last month")
        case "end-prev-month": say("End of last month")
        case "start-current-quarter": say("Start of this quarter")
        case "end-current-quarter": say("End of this quarter")
        case "start-prev-quarter": say("Start of last quarter")
        case "end-prev-quarter": say("End of last quarter")
        case "start-cal-year", "start-accounting-period": say("Start of this year")
        case "end-cal-year", "end-accounting-period": say("End of this year")
        case "start-prev-year": say("Start of last year")
        case "end-prev-year": say("End of last year")
        default: name.replacing("-", with: " ")
        }
    }

    /// Nil is today, to start from.
    public func choose(_ date: Date?, for choice: ReportChoice) { choose(.day(when.dayOf(date ?? clock.now()).rawValue), for: choice) }

    /// The day that stands behind a choice, for a calendar.
    public func date(of choice: ReportChoice) -> Date? {
        guard case .day(let text) = choice.value, let day = Day(text) else { return nil }
        return when.date(of: day)
    }

    // MARK: Colors

    public static func color(_ text: String) -> AccountColor { AccountColor("#" + text.filter(\.isHexDigit).prefix(6)) ?? .usual }
    public static func text(of color: AccountColor) -> String { [color.red, color.green, color.blue].map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }

    // MARK: Links

    /// The account that a link in the page leads to.
    public nonisolated static func account(in link: String) -> Guid? {
        guard let mark = link.range(of: "gnc-register:acct-guid=") else { return nil }
        return Guid(String(link[mark.upperBound...].prefix(32)))
    }
}
