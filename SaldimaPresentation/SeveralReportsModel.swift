// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Several reports on one page, each with its own days and options.
@MainActor
@Observable
public final class SeveralReportsModel: Identifiable {
    public struct Part: Identifiable {
        public let id: Guid
        public let model: ReportModel
    }

    /// More than this takes too long to draw.
    public nonisolated static let most = 20

    public nonisolated let id: Guid
    public var name: String
    public private(set) var parts: [Part] = []
    /// As it was saved last. Nil for a new one.
    private var kept: SavedReport?
    private let saves: SavedReportsModel
    private let ids: any IDGenerator
    private let new: @MainActor (ReportName) -> ReportModel

    init(_ page: SavedReport?, saves: SavedReportsModel, ids: any IDGenerator, new: @escaping @MainActor (ReportName) -> ReportModel) {
        (id, name) = (page?.id ?? ids.guid(), page?.name ?? "")
        (self.saves, self.ids, self.new) = (saves, ids, new)
        kept = page
        parts = opened(page)
    }

    private func open(_ part: SavedReport) -> ReportModel {
        let model = new(part.report)
        model.settings = part.settings
        model.called(part.name)
        return model
    }

    private func opened(_ page: SavedReport?) -> [Part] { (page?.settings.parts ?? []).map { Part(id: $0.id, model: open($0)) } }

    public var isNew: Bool { kept == nil }
    public var isFull: Bool { parts.count >= Self.most }
    public var problem: String? { saves.problem }
    /// Those with a name that can be put on it.
    public var saved: [SavedReport] { saves.reports.filter { $0.report != .several } }

    /// With its usual days and options.
    public func add(_ report: ReportName) { add(new(report), named: "") }

    /// As it is now. What is changed later on the page does not change the saved one, nor the other way around.
    public func add(_ report: SavedReport) { add(open(report), named: report.name) }

    private func add(_ model: ReportModel, named name: String) {
        guard !isFull, ![.several, .party, .register].contains(model.report) else { return }
        model.called(name)
        parts.append(Part(id: ids.guid(), model: model))
    }

    public func remove(_ places: IndexSet) { parts = parts.enumerated().filter { !places.contains($0.offset) }.map(\.element) }

    /// To before the one that stood at that place.
    public func move(_ places: IndexSet, to place: Int) {
        let moved = places.compactMap { parts.indices.contains($0) ? parts[$0] : nil }, all = parts
        parts = all.prefix(place).enumerated().filter { !places.contains($0.offset) }.map(\.element) + moved
            + all.enumerated().dropFirst(place).filter { !places.contains($0.offset) }.map(\.element)
    }

    // MARK: Keeping it

    private var page: SavedReport {
        var settings = ReportSettings()
        settings.parts = parts.map { SavedReport(id: $0.id, name: $0.model.ownName, report: $0.model.report, settings: $0.model.settings) }
        return SavedReport(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), report: .several, settings: settings)
    }

    public var canSave: Bool { !page.name.isEmpty && !parts.isEmpty }

    @discardableResult
    public func save() async -> Bool {
        let page = page
        guard page != kept else { return true }
        guard await saves.keep(page) else { return false }
        kept = page
        return true
    }

    /// After one of its reports was open, and something in it was changed.
    public func keepChanges() async { if !isNew, canSave { await save() } }

    /// What was changed and is not wanted.
    public func discard() {
        guard let kept else { return }
        name = kept.name
        parts = opened(kept)
    }

    // MARK: To take away

    /// Everything has been counted.
    public var isKnown: Bool { !parts.isEmpty && parts.allSatisfy(\.model.isKnown) }

    public func html(isRightToLeft: Bool = false, paper: ReportPaper = .init()) -> String {
        let content = parts.map { part in
            let (html, size) = part.model.printed(isRightToLeft: isRightToLeft, heading: "h2")
            return "<article class=s\(size)>\(html)</article>"
        }.joined()
        return paper.html("<h1>\(PrintedPage.safe(name))</h1>\(content)", size: 10, isRightToLeft: isRightToLeft)
    }
}
