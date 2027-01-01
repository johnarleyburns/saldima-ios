// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Everything that was chosen for a report. Each report uses only some of it.
public struct ReportSettings: Codable, Equatable, Sendable {
    /// "thisYear", which means another one next year, or "custom" for the two days.
    public var period = "thisYear"
    public var from: Day?
    public var to: Day?
    public var choices = ReportChoices()
    public var ledger = LedgerChoices()
    public var chart = ChartChoices()
    public var customers = CustomerChoices()
    public var tax = TaxChoices()
    public var portfolio = PortfolioChoices()
    public var lots = LotChoices()
    public var budgeting = BudgetChoices()
    public var capitalizes = true
    public var feeWord = "Fee"
    /// Nil as long as nobody chose anything.
    public var aging: AgingChoices?
    /// The reports on a page with several. One without a name is called what it is.
    public var parts: [SavedReport]?

    public init() {}
}

/// A report with its settings under a name of its own.
public struct SavedReport: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: Guid
    public var name: String
    public let report: ReportName
    public var settings: ReportSettings

    public init(id: Guid, name: String, report: ReportName, settings: ReportSettings) { (self.id, self.name, self.report, self.settings) = (id, name, report, settings) }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct ListSavedReports: ToolCall, Equatable {
    public static let name = "list_saved_reports"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        /// By name.
        public let reports: [SavedReport]

        public init(reports: [SavedReport]) { self.reports = reports }
    }
}

/// Another one with the same id is replaced.
public struct SaveReport: ToolCall, Equatable {
    public static let name = "save_report"

    public let report: SavedReport

    public init(report: SavedReport) { self.report = report }

    public typealias Reply = ListSavedReports.Reply
}

public struct DeleteSavedReport: ToolCall, Equatable {
    public static let name = "delete_saved_report"

    public let id: Guid

    public init(id: Guid) { self.id = id }

    public typealias Reply = ListSavedReports.Reply
}
