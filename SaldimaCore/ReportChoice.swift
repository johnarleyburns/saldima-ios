// SPDX-License-Identifier: AGPL-3.0-only

/// One thing that a person can choose about a report that comes from a file.
public struct ReportChoice: Identifiable, Equatable, Sendable, Codable {
    public enum Kind: Equatable, Sendable, Codable {
        case flag
        case text(lines: Bool)
        case number(from: Double, to: Double, step: Double)
        /// One of these, or any of them.
        case one([Named])
        case several([Named])
        /// Nil for any day, or the names of days.
        case day([String]?)
        /// Only these kinds of account, or all.
        case account(types: Set<String>)
        case accounts(types: Set<String>)
        /// "ff8000"
        case color
        /// In hundredths of the page, or in points above 100.
        case size
        /// Something the app does not show.
        case hidden
    }

    public struct Named: Hashable, Sendable, Codable {
        public let key: String
        public let title: String

        public init(key: String, title: String) { (self.key, self.title) = (key, title) }
    }

    public enum Value: Hashable, Sendable, Codable {
        case flag(Bool)
        case text(String)
        case number(Double)
        case one(String)
        case several([String])
        /// "2026-01-31", or "start-this-month"
        case day(String)
        case accounts([Guid])
        case none
    }

    public let section: String
    public let name: String
    /// Decides the order within its section.
    public let key: String
    public let explanation: String
    public let kind: Kind
    public var value: Value

    public init(section: String, name: String, key: String, explanation: String, kind: Kind, value: Value) {
        (self.section, self.name, self.key, self.explanation, self.kind, self.value) = (section, name, key, explanation, kind, value)
    }

    public var id: String { section + "/" + name }
}
