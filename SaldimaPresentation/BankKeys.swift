// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The addresses that SimpleFIN gives out. Whoever has one can read the bank
/// transactions behind it, so they stay in the Keychain, on this phone only.
public protocol BankKeys: Sendable {
    func keep(_ address: String, for connection: Guid) async throws
    /// Nil when there is none: on a new phone, or after its passcode was removed.
    func address(for connection: Guid) async throws -> String?
    func forget(_ connection: Guid) async throws
}
