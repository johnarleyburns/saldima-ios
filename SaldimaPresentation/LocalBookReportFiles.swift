// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

extension LocalBook {
    func listReportFiles() throws -> ListReportFiles.Reply { .init(files: try reportFiles()) }

    func addReportFile(_ call: AddReportFile) async throws -> ListReportFiles.Reply {
        guard call.text.utf8.count <= 2_000_000 else { throw Self.invalid(say("This file is too large.")) }
        let found = try await telling { try await opened().store.reports(in: ReportFile(text: call.text), today: today, locale: when.locale) }
        guard !found.isEmpty else { throw Self.invalid(say("There is no report in this file.")) }
        let reports = found.map { ReportFileCard.Report(id: $0.id, name: $0.name, tip: $0.tip) }
        var all = try reportFiles()
        if let place = all.firstIndex(where: { $0.name == call.fileName }) {
            (all[place].text, all[place].reports) = (call.text, reports)
        } else {
            guard all.count < 100 else { throw Self.invalid(say("There are too many files with reports.")) }
            all.append(ReportFileCard(id: ids.guid(), name: call.fileName, text: call.text, reports: reports))
        }
        return try await keep(all)
    }

    func deleteReportFile(_ id: Guid) async throws -> ListReportFiles.Reply { try await keep(reportFiles().filter { $0.id != id }) }

    func fileReport(_ file: Guid, _ report: String) async throws -> GetFileReport.Reply {
        guard let card = try reportFiles().first(where: { $0.id == file }) else { throw Self.invalid(say("This file is no longer there.")) }
        let chosen = card.chosen[report] ?? [:], code = ReportFile(text: card.text), store = try opened().store, today = today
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
