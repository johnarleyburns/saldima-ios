// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Two Keychain slots, kept on this phone only and never in a backup. Everything
/// throws `VaultError`.
public protocol Keychain: Sendable {
    /// Whether the phone has a passcode.
    func canGuard() async -> Bool
    /// The slot that only Face ID or the passcode opens.
    func setGuarded(_ data: Data) async throws
    func guarded() async throws -> Data
    /// The slot that never prompts.
    func setPlain(_ data: Data) async throws
    func plain() async throws -> Data?
    func eraseAll() async throws
}

/// Keeps the cache key in the guarded slot and the refresh token, encrypted with
/// that key, in the plain one. The token changes every hour; the key never does.
/// So one prompt opens both, and renewing the token needs none.
public struct GuardedVault: SecretVault {
    private static let binding = Data("saldima refresh token".utf8)

    private let keychain: any Keychain
    private let cryptography: any Cryptography

    public init(keychain: any Keychain, cryptography: any Cryptography) {
        self.keychain = keychain
        self.cryptography = cryptography
    }

    public func canStore() async -> Bool { await keychain.canGuard() }

    public func isFilled() async -> Bool {
        await (try? keychain.plain()) != nil
    }

    public func open() async throws -> Secret {
        let key = try await keychain.guarded()
        guard let sealed = try await keychain.plain() else { throw VaultError.empty }
        guard let token = try? cryptography.open(sealed, key: key, binding: Self.binding) else {
            // A sign-in that was cut off halfway. It cannot be saved.
            try? await keychain.eraseAll()
            throw VaultError.empty
        }
        return Secret(refreshToken: String(decoding: token, as: UTF8.self), cacheKey: key)
    }

    public func store(_ secret: Secret) async throws {
        guard await keychain.canGuard() else { throw VaultError.noPasscode }
        try await keychain.eraseAll()
        try await keychain.setGuarded(secret.cacheKey)
        try await setToken(of: secret)
    }

    public func renew(_ secret: Secret) async throws {
        // Signed out while the new token was on its way.
        guard try await keychain.plain() != nil else { throw VaultError.empty }
        try await setToken(of: secret)
    }

    public func erase() async throws { try await keychain.eraseAll() }

    private func setToken(of secret: Secret) async throws {
        guard let sealed = try? cryptography.seal(
            Data(secret.refreshToken.utf8), key: secret.cacheKey, binding: Self.binding)
        else { throw VaultError.failed }
        try await keychain.setPlain(sealed)
    }
}
