// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

extension LocalBook {
    func listSavedReports() throws -> ListSavedReports.Reply { .init(reports: try savedReports()) }

    func saveReport(_ call: SaveReport) async throws -> ListSavedReports.Reply {
        var saved = call.report
        saved.name = String(saved.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard !saved.name.isEmpty else { throw Self.invalid(say("Give it a name.")) }
        if saved.report == .several {
            guard let parts = saved.settings.parts, !parts.isEmpty else { throw Self.invalid(say("Choose at least one report.")) }
            guard parts.count <= SeveralReportsModel.most, !parts.contains(where: { $0.report == .several || $0.report == .party }) else { throw Self.invalid(say("There are too many reports on this page.")) }
        }
        guard saved.report != .party else { throw Self.invalid(say("This report is about customers.")) }
        var all = try savedReports().filter { $0.id != saved.id }
        guard all.count < 500 else { throw Self.invalid(say("There are too many saved reports.")) }
        all.append(saved)
        return try await keep(all)
    }

    func deleteSavedReport(_ id: Guid) async throws -> ListSavedReports.Reply { try await keep(savedReports().filter { $0.id != id }) }

    private func keep(_ reports: [SavedReport]) async throws -> ListSavedReports.Reply {
        let id = try opened().id, data = try JSONEncoder().encode(reports)
        try await saving { try books.saveReports(data, of: id) }
        return try listSavedReports()
    }

    private func savedReports() throws -> [SavedReport] {
        guard let data = try books.reports(of: opened().id) else { return [] }
        return SavedReportFile.read(data).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum SavedReportFile {
    /// One that a later version of the app wrote may name a report or a choice that this one does not know. The others are still there. And one from an
    /// earlier version lacks choices that came since: those are as they usually are.
    static func read(_ data: Data) -> [SavedReport] {
        if let all = try? JSONDecoder().decode([SavedReport].self, from: data) { return all }
        guard let parts = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return parts.compactMap { part in
            if let whole = try? decode(part) { return whole }
            guard let report = (part["report"] as? String).flatMap(ReportName.init(rawValue:)), let id = (part["id"] as? String).flatMap(Guid.init) else { return nil }
            var part = part
            // The same for each report on a page with several.
            if var settings = part["settings"] as? [String: Any], let inner = settings["parts"], let data = try? JSONSerialization.data(withJSONObject: inner),
               let known = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(read(data))) {
                settings["parts"] = known
                part["settings"] = settings
            }
            var usual = ReportSettings()
            (usual.choices, usual.ledger, usual.chart) = (.usual(for: report), .usual(for: report), .usual(for: report))
            if (part["settings"] as? [String: Any])?["aging"] != nil { usual.aging = AgingChoices() }
            guard let plain = try? JSONEncoder().encode(SavedReport(id: id, name: "", report: report, settings: usual)), let start = try? JSONSerialization.jsonObject(with: plain) as? [String: Any]
            else { return nil }
            return try? decode(merge(part, over: start))
        }
    }

    private static func decode(_ part: [String: Any]) throws -> SavedReport { try JSONDecoder().decode(SavedReport.self, from: JSONSerialization.data(withJSONObject: part)) }

    private static func merge(_ new: [String: Any], over old: [String: Any]) -> [String: Any] {
        old.merging(new) { was, now in
            if let was = was as? [String: Any], let now = now as? [String: Any] { return merge(now, over: was) }
            return now
        }
    }
}
