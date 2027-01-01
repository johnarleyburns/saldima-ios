// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

extension LocalBook {
    func listReportFiles() throws -> ListReportFiles.Reply { .init(files: try reportFiles()) }

    func addReportFiles(_ call: AddReportFiles) async throws -> ListReportFiles.Reply {
        guard call.files.allSatisfy({ $0.text.utf8.count <= 2_000_000 }) else { throw Self.invalid(say("This file is too large.")) }
        var all = try reportFiles()
        let texts = Dictionary(all.map { ($0.name, $0.text) } + call.files.map { ($0.name, $0.text) }) { _, new in new }
        var found: [(file: AddReportFiles.File, reports: [ReportFileCard.Report])] = []
        for file in call.files {
            // What goes with a report, such as its colors, is no program.
            let isProgram = file.name.lowercased().hasSuffix(".scm") || file.text.contains("define-report")
            let code = ReportFile(text: file.text, others: texts.filter { $0.key != file.name }), store = try opened().store, today = today
            let reports = try await telling { try await isProgram ? store.reports(in: code, today: today, locale: when.locale) : [] }
            found.append((file, reports.map { .init(id: $0.id, name: $0.name, tip: $0.tip) }))
        }
        guard found.contains(where: { !$0.reports.isEmpty }) else { throw Self.invalid(say("There is no report in this file.")) }
        for (file, reports) in found {
            if let place = all.firstIndex(where: { $0.name == file.name }) {
                (all[place].text, all[place].reports) = (file.text, reports)
            } else {
                guard all.count < 100 else { throw Self.invalid(say("There are too many files with reports.")) }
                all.append(ReportFileCard(id: ids.guid(), name: file.name, text: file.text, reports: reports))
            }
        }
        return try await keep(all)
    }

    func deleteReportFile(_ id: Guid) async throws -> ListReportFiles.Reply { try await keep(reportFiles().filter { $0.id != id }) }

    func fileReport(_ file: Guid, _ report: String) async throws -> GetFileReport.Reply {
        let all = try reportFiles()
        guard let card = all.first(where: { $0.id == file }) else { throw Self.invalid(say("This file is no longer there.")) }
        let others = Dictionary(all.filter { $0.id != file }.map { ($0.name, $0.text) }) { one, _ in one }
        let chosen = card.chosen[report] ?? [:], code = ReportFile(text: card.text, others: others), store = try opened().store, today = today
        return try await telling {
            let page = try await store.page(of: report, in: code, chosen, today: today, locale: when.locale)
            return .init(choices: page.choices, html: page.html)
        }
    }

    func chooseFileReport(_ call: ChooseFileReport) async throws -> GetFileReport.Reply {
        var all = try reportFiles()
        guard let place = all.firstIndex(where: { $0.id == call.file }) else { throw Self.invalid(say("This file is no longer there.")) }
        all[place].chosen[call.report] = call.chosen.isEmpty ? nil : call.chosen
        _ = try await keep(all)
        return try await fileReport(call.file, call.report)
    }

    private var today: String { when.dayOf(clock.now()).rawValue }

    /// What the file's writer has to know is in the words of the language.
    private func telling<Value: Sendable>(_ work: () async throws -> Value) async throws -> Value {
        do { return try await work() } catch let trouble as ReportFile.Trouble {
            if let other = trouble.lacks { throw Self.invalid(say("This report also needs the file “\(other)”. Choose all its files at once.")) }
            throw Self.invalid(trouble.isEndless ? say("The report took too long and was stopped.") : say("The file has a mistake, or needs something that Saldima does not have: \(trouble.message)"))
        }
    }

    private func keep(_ files: [ReportFileCard]) async throws -> ListReportFiles.Reply {
        let id = try opened().id, data = try JSONEncoder().encode(files)
        try await saving { try books.saveReportFiles(data, of: id) }
        return try listReportFiles()
    }

    private func reportFiles() throws -> [ReportFileCard] {
        guard let data = try books.reportFiles(of: opened().id) else { return [] }
        return ((try? JSONDecoder().decode([ReportFileCard].self, from: data)) ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
