// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// All this phone needs to open the book, behind one Face ID or passcode prompt.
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

/// Where the sign-in lives between launches. Everything throws `VaultError`.
public protocol SecretVault: Sendable {
    /// Whether this phone could keep a sign-in safely at all.
    func canStore() async -> Bool
    /// Whether there is something to open. Never prompts.
    func isFilled() async -> Bool
    /// Asks for Face ID or the passcode.
    func open() async throws -> Secret
    /// Keeps a new sign-in in place of whatever was there. Never prompts.
    func store(_ secret: Secret) async throws
    /// Swaps in a renewed refresh token, all or nothing. Never prompts: it happens
    /// while the person is doing something else.
    func renew(_ secret: Secret) async throws
    func erase() async throws
}
