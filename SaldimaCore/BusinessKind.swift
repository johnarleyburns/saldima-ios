// SPDX-License-Identifier: AGPL-3.0-only

/// Invoices go to customers, bills come from vendors. GnuCash keeps both alike.
public enum BusinessKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case invoice, bill

    public var id: Self { self }

    /// The type of the account that holds what is still to be paid.
    public var accountType: String { self == .invoice ? "RECEIVABLE" : "PAYABLE" }
}
