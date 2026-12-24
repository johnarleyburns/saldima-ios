// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaCore

/// How long the app may be out of sight before it asks again.
public enum LockDelay: Int, CaseIterable, Sendable {
    case immediately = 0
    case oneMinute = 1
    case fiveMinutes = 5
    case fifteenMinutes = 15

    public static let standard = LockDelay.fiveMinutes

    public var seconds: TimeInterval { TimeInterval(rawValue * 60) }
}

/// Decides when the book is open. While it is locked, nothing here holds the
/// secret.
@MainActor
@Observable
public final class LockController {
    public enum State: Equatable, Sendable {
        /// Not yet known. Nothing is shown.
        case starting
        case signedOut
        case locked(Trouble?)
        /// The prompt is on the screen.
        case unlocking
        case unlocked(Secret)
    }

    public enum Trouble: Equatable, Sendable {
        case notRecognised
        case noPasscode
        case failed
    }

    /// What iOS tells an app about being in front. The Face ID prompt itself
    /// makes the app `inactive`, so only `background` counts as leaving.
    public enum Scene: Sendable {
        case active
        case inactive
        case background
    }

    public private(set) var state: State = .starting {
        didSet { onChange?(state) }
    }
    public var delay: LockDelay

    /// Told at once, so that nothing opened with the secret outlives it.
    @ObservationIgnored public var onChange: (@MainActor (State) -> Void)?

    private let vault: any SecretVault
    private let clock: any Clock
    private var leftAt: Date?
    /// One prompt comes by itself each time the app is opened. After that it
    /// takes a tap, so closing the prompt does not bring it straight back.
    private var mayPromptByItself = true
    /// Makes the answer to an older question worthless.
    private var generation = 0

    public init(vault: any SecretVault, clock: any Clock, delay: LockDelay = .standard) {
        self.vault = vault
        self.clock = clock
        self.delay = delay
    }

    /// Call once, when the app starts.
    public func start() async {
        guard state == .starting else { return }
        let isFilled = await vault.isFilled()
        guard state == .starting else { return }
        state = isFilled ? .locked(nil) : .signedOut
        await promptByItself()
    }

    public func sceneChanged(to scene: Scene) async {
        switch scene {
        case .inactive:
            break
        case .background:
            if leftAt == nil { leftAt = clock.now() }
            if delay == .immediately { lock() }
            mayPromptByItself = true
        case .active:
            lockIfAwayTooLong()
            leftAt = nil
            await promptByItself()
        }
    }

    /// The button on the lock screen.
    public func unlock() async {
        guard case .locked = state else { return }
        mayPromptByItself = false
        generation += 1
        let asked = generation
        state = .unlocking
        let next: State
        do {
            next = .unlocked(try await vault.open())
        } catch {
            next = switch error as? VaultError {
            case .cancelled: .locked(nil)
            case .refused: .locked(.notRecognised)
            case .noPasscode: .locked(.noPasscode)
            case .empty: .signedOut
            case .failed, nil: .locked(.failed)
            }
        }
        // Signed out, or locked again, while the prompt was up.
        guard asked == generation, state == .unlocking else { return }
        state = next
        // The prompt can outlast the app being in front.
        if leftAt != nil, delay == .immediately { lock() }
    }

    /// Forgets the secret now.
    public func lock() {
        if case .unlocked = state { state = .locked(nil) }
    }

    /// Keeps a new sign-in and opens the book with it.
    public func signedIn(_ secret: Secret) async throws {
        try await vault.store(secret)
        generation += 1
        state = .unlocked(secret)
    }

    /// Forgets the sign-in. The screen changes even if the Keychain objects,
    /// and then the error says the phone still holds something.
    public func signOut() async throws {
        generation += 1
        state = .signedOut
        try await vault.erase()
    }

    private func lockIfAwayTooLong() {
        guard let leftAt else { return }
        let away = clock.now().timeIntervalSince(leftAt)
        // Going back in time means the clock was changed, so it proves nothing.
        if away < 0 || away >= delay.seconds { lock() }
    }

    private func promptByItself() async {
        guard mayPromptByItself, case .locked = state else { return }
        await unlock()
    }
}
