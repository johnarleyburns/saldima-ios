// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A Keychain whose prompt is answered by the test.
public actor FakeVault: SecretVault {
    public enum Answer: Sendable {
        case yes
        case no(VaultError)
    }

    public private(set) var secret: Secret?
    public private(set) var prompts = 0
    private var answer: Answer = .yes
    private var storeError: VaultError?
    private var eraseError: VaultError?
    private var holds = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []

    public init(_ secret: Secret? = nil) {
        self.secret = secret
    }

    public func willAnswer(_ answer: Answer) { self.answer = answer }
    public func willFailToStore(_ error: VaultError?) { storeError = error }
    public func willFailToErase(_ error: VaultError?) { eraseError = error }

    /// Leaves the next prompt on the screen until `answerNow`.
    public func hold() { holds = true }

    public func answerNow() {
        holds = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// Returns once a held prompt is on the screen.
    public func promptAppears() async {
        guard waiting.isEmpty else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    public func canStore() -> Bool { storeError != .noPasscode }
    public func isFilled() -> Bool { secret != nil }

    public func open() async throws -> Secret {
        prompts += 1
        if holds {
            await withCheckedContinuation { continuation in
                waiting.append(continuation)
                arrivals.forEach { $0.resume() }
                arrivals = []
            }
        }
        if case .no(let error) = answer { throw error }
        guard let secret else { throw VaultError.empty }
        return secret
    }

    public func store(_ secret: Secret) throws {
        if let storeError { throw storeError }
        self.secret = secret
    }

    public func renew(_ secret: Secret) throws {
        if let storeError { throw storeError }
        guard self.secret != nil else { throw VaultError.empty }
        self.secret = secret
    }

    public func erase() throws {
        if let eraseError { throw eraseError }
        secret = nil
    }
}
