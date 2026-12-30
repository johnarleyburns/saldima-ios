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
    private let tools: any ToolCaller
    private let ids: any IDGenerator

    init(tools: any ToolCaller, ids: any IDGenerator) { (self.tools, self.ids) = (tools, ids) }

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
