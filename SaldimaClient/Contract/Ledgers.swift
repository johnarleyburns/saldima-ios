// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Takes in a file with several accounts, categories or shares: from Quicken, a broker or GnuCash. First as a trial.
public struct TakeLedger: ToolCall, Equatable {
    public static let name = "take_ledger"

    /// Where something goes. Without an account it is a new one with the name from the file.
    public struct Target: Codable, Equatable, Hashable, Sendable {
        public let accountId: Guid?

        public init(accountId: Guid?) { self.accountId = accountId }
    }

    public let file: Data
    public let fileName: String
    public let dayFirst: Bool
    /// What somebody chose, by the names in the file.
    public let targets: [String: Target]
    public let isTrial: Bool

    public init(file: Data, fileName: String, dayFirst: Bool, targets: [String: Target] = [:], isTrial: Bool) {
        (self.file, self.fileName, self.dayFirst, self.targets, self.isTrial) = (file, fileName, dayFirst, targets, isTrial)
    }

    public struct Place: Codable, Equatable, Hashable, Identifiable, Sendable {
        public enum Kind: String, Codable, Sendable { case account, category, shares, unplaced }

        /// Its name in the file.
        public let id: String
        public let kind: Kind
        /// Nil when somebody has to choose.
        public let target: Target?

        public init(id: String, kind: Kind, target: Target?) { (self.id, self.kind, self.target) = (id, kind, target) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let places: [Place]
        public let new: Int
        public let known: Int
        public let warnings: [String]
        public let asksForDates: Bool
        public let from: Day?
        public let to: Day?

        public init(places: [Place], new: Int, known: Int, warnings: [String], asksForDates: Bool, from: Day?, to: Day?) {
            (self.places, self.new, self.known, self.warnings, self.asksForDates, self.from, self.to) = (places, new, known, warnings, asksForDates, from, to)
        }
    }
}
