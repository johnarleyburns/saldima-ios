// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// All this phone needs to open the book: one item, opened by one Face ID or
/// passcode prompt.
public struct Secret: Codable, Equatable, Sendable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable {
    public var refreshToken: String
    /// Opens the encrypted copy of what was last shown.
    public let cacheKey: Data

    public init(refreshToken: String, cacheKey: Data) {
        self.refreshToken = refreshToken
        self.cacheKey = cacheKey
    }

    /// Never the contents, wherever this ends up being printed.
    public var description: String { "Secret" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

public enum VaultError: Error, Equatable, Sendable {
    /// The person closed the prompt.
    case cancelled
    /// Not recognised, or locked out for now.
    case refused
    /// There is nothing stored. Removing the phone's passcode does this too.
    case empty
    /// The phone has no passcode, so nothing can be kept safely on it.
    case noPasscode
    case failed
}

/// The Keychain, seen from the packages. Every method may throw `VaultError`.
public protocol SecretVault: Sendable {
    /// Whether there is something to open. Never prompts.
    func isFilled() async -> Bool
    /// Asks for Face ID or the passcode.
    func open() async throws -> Secret
    /// Replaces what is stored. Never prompts, and never leaves nothing behind.
    func store(_ secret: Secret) async throws
    func erase() async throws
}
