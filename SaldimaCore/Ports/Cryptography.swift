// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Hashing, randomness and sealing come from the system, through an adapter in the app:
/// this package must not carry its own.
public protocol Cryptography: Sendable {
    func sha256(_ data: Data) -> Data
    /// Unpredictable bytes, fit for secrets.
    func randomBytes(_ count: Int) -> Data
    /// Encrypts so that any change is noticed. `binding` is not stored, and has to
    /// be the same again to open it.
    func seal(_ data: Data, key: Data, binding: Data) throws -> Data
    /// Throws if anything about it is wrong.
    func open(_ sealed: Data, key: Data, binding: Data) throws -> Data

    // What a password-protected backup is made of.

    func hmacSHA256(_ data: Data, key: Data) -> Data
    /// ChaCha20-Poly1305: as long as `data`, and 16 bytes that prove it whole.
    func sealChaCha(_ data: Data, key: Data, nonce: Data) throws -> Data
    func openChaCha(_ sealed: Data, key: Data, nonce: Data) throws -> Data
}
