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

/// GnuCash's sales tax tables. The file is read and written; invoices do not use them yet.
/// Links to the table it was made from (`taxtable:parent`, `taxtable:child`) stay in the file.
public struct TaxTable: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let name: String
    public let refcount: Int
    public let invisible: Bool
    public let entries: [TaxTableEntry]

    public var id: Guid { guid }

    public init(guid: Guid, name: String, refcount: Int = 0, invisible: Bool = false, entries: [TaxTableEntry] = []) {
        self.guid = guid
        self.name = name
        self.refcount = refcount
        self.invisible = invisible
        self.entries = entries
    }
}
