// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Hashing and randomness come from the system, through an adapter in the app:
/// this package must not carry its own.
public protocol Cryptography: Sendable {
    func sha256(_ data: Data) -> Data
    /// Unpredictable bytes, fit for secrets.
    func randomBytes(_ count: Int) -> Data
}
