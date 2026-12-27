// SPDX-License-Identifier: AGPL-3.0-only

/// Invoices go to customers, bills come from vendors, and vouchers say what employees spent
/// for the business. GnuCash keeps all of them alike.
public enum BusinessKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case invoice, bill, voucher

    public var id: Self { self }

    /// The type of the account that holds what is still to be paid.
    public var accountType: String { self == .invoice ? "RECEIVABLE" : "PAYABLE" }

    /// The one of these that is meant.
    public func pick<Value>(_ invoice: Value, _ bill: Value, _ voucher: Value) -> Value {
        switch self {
        case .invoice: invoice
        case .bill: bill
        case .voucher: voucher
        }
    }
}
