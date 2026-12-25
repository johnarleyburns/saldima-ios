// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// The real `tte:type` enum's two serialized string values
/// (`GncAmountType`/`gncAmountTypeToString`, `libgnucash/engine/
/// gncTaxTable.c`) -- confirmed against the real engine source, never a
/// third "neither" state.
public enum TaxTableEntryType: String, Sendable, Hashable, Codable {
    case value = "VALUE"
    case percent = "PERCENT"
}

/// A GnuCash `GncTaxTableEntry`: one line of a `TaxTable`, tagging an
/// account with either a flat `amount` or a `amount`-percent-of-subtotal
/// rate depending on `type`. Confirmed against the real engine/XML
/// backend source (`libgnucash/engine/gncTaxTable.h`,
/// `libgnucash/backend/xml/gnc-tax-table-xml-v2.cpp`) rather than guessed.
/// Real GnuCash never gives an entry its own GUID -- it's written inline,
/// nested directly inside its owning table's `taxtable:entries` -- so,
/// unlike every other business-object row in this engine, this type has
/// no `id`/`Identifiable` conformance.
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

/// A GnuCash `GncTaxTable` (desktop's "Sales Tax Tables"): a named list of
/// `TaxTableEntry` lines that an invoice/bill line item's tax reference
/// would apply.
///
/// Milestone scope for this task: modeled and round-tripped through
/// `XMLBookDocument` only -- **not** wired into invoice/bill line items or
/// tax calculation. Surfacing it in the Receipts/Invoices entry UI (and
/// computing the actual tax split on posting) is reasonable future
/// follow-up work, not attempted here.
///
/// `taxtable:parent`/`taxtable:child` (the real immutable-snapshot links,
/// the same mechanism `GncBillTerm` uses) are deliberately not modeled as
/// fields here, for the same reason as `BillTerm`'s own doc comment:
/// implementing that snapshot mechanism is out of scope. The underlying
/// `XNode` round trip still keeps them untouched on any real file that
/// already has them.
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
