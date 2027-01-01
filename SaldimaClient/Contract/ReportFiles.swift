// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A file with reports in Scheme that somebody added to the book, with what was chosen about them.
public struct ReportFileCard: Codable, Equatable, Identifiable, Sendable {
    public struct Report: Codable, Hashable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let tip: String

        public init(id: String, name: String, tip: String) { (self.id, self.name, self.tip) = (id, name, tip) }
    }

    public let id: Guid
    /// "sales.scm"
    public let name: String
    public var text: String
    /// None when other files only take something from it.
    public var reports: [Report]
    /// Of each report, only what is not as the file has it.
    public var chosen: [String: [String: ReportChoice.Value]]

    public init(id: Guid, name: String, text: String, reports: [Report], chosen: [String: [String: ReportChoice.Value]] = [:]) {
        (self.id, self.name, self.text, self.reports, self.chosen) = (id, name, text, reports, chosen)
    }
}

public struct ListReportFiles: ToolCall, Equatable {
    public static let name = "list_report_files"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let files: [ReportFileCard]

        public init(files: [ReportFileCard]) { self.files = files }
    }
}

/// One with the same name takes the place of the other. Several at once can need each other.
public struct AddReportFiles: ToolCall, Equatable {
    public static let name = "add_report_files"

    public struct File: Codable, Equatable, Sendable {
        public let name: String
        public let text: String

        public init(name: String, text: String) { (self.name, self.text) = (name, text) }
    }

    public let files: [File]

    public init(files: [File]) { self.files = files }

    public typealias Reply = ListReportFiles.Reply
}

public struct DeleteReportFile: ToolCall, Equatable {
    public static let name = "delete_report_file"

    public let id: Guid

    public init(id: Guid) { self.id = id }

    public typealias Reply = ListReportFiles.Reply
}

/// What can be chosen about a report, with what was chosen last.
public struct GetFileReport: ToolCall, Equatable {
    public static let name = "get_file_report"

    public let file: Guid
    public let report: String

    public init(file: Guid, report: String) { (self.file, self.report) = (file, report) }

    public struct Reply: Codable, Equatable, Sendable {
        public let choices: [ReportChoice]
        public let html: String

        public init(choices: [ReportChoice], html: String) { (self.choices, self.html) = (choices, html) }
    }
}

/// Keeps what was chosen. Everything that is not in it is as the file has it.
public struct ChooseFileReport: ToolCall, Equatable {
    public static let name = "choose_file_report"

    public let file: Guid
    public let report: String
    public let chosen: [String: ReportChoice.Value]

    public init(file: Guid, report: String, chosen: [String: ReportChoice.Value]) { (self.file, self.report, self.chosen) = (file, report, chosen) }

    public typealias Reply = GetFileReport.Reply
}
