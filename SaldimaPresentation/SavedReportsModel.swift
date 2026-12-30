// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The reports that somebody keeps under names of their own.
@MainActor
@Observable
public final class SavedReportsModel {
    public private(set) var reports: [SavedReport] = []
    public var problem: String?
    /// What came of a file from GnuCash.
    public var notice: String?
    private let tools: any ToolCaller
    private let ids: any IDGenerator
    private let clock: any Clock
    private let when: WhenText

    init(tools: any ToolCaller, clock: any Clock, ids: any IDGenerator, when: WhenText) { (self.tools, self.clock, self.ids, self.when) = (tools, clock, ids, when) }

    public func load() async { await run { try await $0.call(ListSavedReports()).reports } }

    /// The name that the settings start with when they are saved.
    public func suggestion(for model: ReportModel) -> String { reports.first { $0.id == model.savedId }?.name ?? model.title }

    /// Under the name of one that is there, it takes its place.
    @discardableResult
    public func save(_ model: ReportModel, as name: String) async -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = reports.first { $0.report == model.report && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        let saved = SavedReport(id: old?.id ?? ids.guid(), name: name, report: model.report, settings: model.settings)
        guard await run({ try await $0.call(SaveReport(report: saved)).reports }) else { return false }
        model.savedAs(saved)
        return true
    }

    /// A page with several, new or changed.
    func keep(_ page: SavedReport) async -> Bool { await run { try await $0.call(SaveReport(report: page)).reports } }

    // MARK: GnuCash

    /// Where desktop GnuCash keeps them.
    public nonisolated static let fileName = "saved-reports-2.8"

    /// For GnuCash. Nil without any.
    public var file: String? { reports.isEmpty ? nil : GnuCashReports.write(reports, today: when.dayOf(clock.now())) }

    /// Takes in the reports that were saved in GnuCash.
    public func takeIn(_ file: Data) async {
        guard let text = String(data: file, encoding: .utf8),
              let found = try? GnuCashReports.read(text, today: when.dayOf(clock.now()), dayOf: when.dayOf, ids: ids), !found.reports.isEmpty || !found.unknown.isEmpty
        else { return notice = say("This is not a file with saved reports of GnuCash.") }
        for report in found.reports {
            guard await run({ try await $0.call(SaveReport(report: report)).reports }) else {
                (notice, problem) = (problem, nil)
                return
            }
        }
        let count = "\(found.reports.count)"
        notice = [
            say("Reports taken in: \(count)."),
            found.unknown.isEmpty ? nil : say("Saldima has no page for these: \(found.unknown.formatted(.list(type: .and).locale(when.locale)))."),
            found.leftOut.isEmpty ? nil : say("These options do not exist here: \(found.leftOut.sorted().formatted(.list(type: .and).locale(when.locale)))."),
        ].compactMap(\.self).joined(separator: " ")
    }

    public func delete(_ report: SavedReport) async { await run { try await $0.call(DeleteSavedReport(id: report.id)).reports } }

    @discardableResult
    private func run(_ work: (any ToolCaller) async throws -> [SavedReport]) async -> Bool {
        do {
            (reports, problem) = (try await work(tools), nil)
            return true
        } catch {
            if let found = LoadTrouble(error) { if case .refused(let words) = found { problem = words } else { problem = found.short } }
            return false
        }
    }
}
