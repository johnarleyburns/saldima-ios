// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// How a line of a tax table counts. The words are those in the file.
public enum TaxTableEntryType: String, Sendable, Hashable, Codable {
    case value = "VALUE"
    case percent = "PERCENT"
}

/// One line of a tax table: so much, or so many percent, to this account. It has no ID of its own.
public struct TaxTableEntry: Sendable, Hashable {
    public let accountGuid: Guid
    public let type: TaxTableEntryType
    public let amount: Money

    public init(accountGuid: Guid, type: TaxTableEntryType, amount: Money) {
        self.accountGuid = accountGuid
        self.type = type
        self.amount = amount
    }
}

/// GnuCash's sales tax tables. A posted invoice has a hidden copy of the one on its lines, so
/// that a new rate does not change it.
public struct TaxTable: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let name: String
    public let refcount: Int
    public let invisible: Bool
    /// Set on a hidden copy: the table it was made from.
    public let parent: Guid?
    public let entries: [TaxTableEntry]

    public var id: Guid { guid }

    public init(guid: Guid, name: String, refcount: Int = 0, invisible: Bool = false, parent: Guid? = nil, entries: [TaxTableEntry] = []) {
        self.guid = guid
        self.name = name
        self.refcount = refcount
        self.invisible = invisible
        self.entries = entries
        self.parent = parent
    }
}
