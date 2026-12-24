// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("Lock")
struct LockControllerTests {
    private let secret = Secret(refreshToken: "refresh", cacheKey: Data([1]))
    private let clock = ManualClock(Date(timeIntervalSince1970: 1_800_000_000))
    private let vault: FakeVault

    init() {
        vault = FakeVault(Secret(refreshToken: "refresh", cacheKey: Data([1])))
    }

    private func opened(delay: LockDelay = .standard) async -> LockController {
        let lock = LockController(vault: vault, clock: clock, delay: delay)
        await lock.start()
        #expect(lock.state == .unlocked(secret))
        return lock
    }

    @Test("shows nothing until it knows, then asks once by itself")
    func launch() async {
        let lock = LockController(vault: vault, clock: clock)
        #expect(lock.state == .starting)
        await lock.start()
        #expect(lock.state == .unlocked(secret))
        #expect(await vault.prompts == 1)
        await lock.start()
        #expect(await vault.prompts == 1)
    }

    @Test("with nothing stored there is nothing to unlock, and no prompt")
    func signedOut() async {
        let empty = FakeVault()
        let lock = LockController(vault: empty, clock: clock)
        await lock.start()
        await lock.sceneChanged(to: .active)
        await lock.unlock()
        #expect(lock.state == .signedOut)
        #expect(await empty.prompts == 0)
    }

    @Test("locks at its delay, and not a second before", arguments: [
        LockDelay.oneMinute, .fiveMinutes, .fifteenMinutes,
    ])
    func delay(_ delay: LockDelay) async throws {
        let lock = await opened(delay: delay)
        await lock.sceneChanged(to: .background)
        try clock.advance(by: delay.seconds - 1)
        await lock.sceneChanged(to: .active)
        #expect(lock.state == .unlocked(secret))
        #expect(await vault.prompts == 1)

        await vault.willAnswer(.no(.cancelled))
        await lock.sceneChanged(to: .background)
        try clock.advance(by: delay.seconds)
        await lock.sceneChanged(to: .active)
        #expect(lock.state == .locked(nil))
        #expect(await vault.prompts == 2)
    }

    @Test("immediately means before the app is even out of sight")
    func immediately() async {
        let lock = await opened(delay: .immediately)
        await lock.sceneChanged(to: .inactive)
        #expect(lock.state == .unlocked(secret))
        await lock.sceneChanged(to: .background)
        #expect(lock.state == .locked(nil))
    }

    @Test("time away is counted from leaving, however many times iOS says so")
    func repeatedBackground() async throws {
        let lock = await opened()
        await vault.willAnswer(.no(.cancelled))
        await lock.sceneChanged(to: .background)
        try clock.advance(by: 200)
        await lock.sceneChanged(to: .background)
        try clock.advance(by: 200)
        await lock.sceneChanged(to: .active)
        #expect(lock.state == .locked(nil))
    }

    @Test("a clock set back locks, because the time away is unknown")
    func clockSetBack() async {
        let lock = await opened()
        await vault.willAnswer(.no(.cancelled))
        await lock.sceneChanged(to: .background)
        clock.set(clock.now().addingTimeInterval(-1))
        await lock.sceneChanged(to: .active)
        #expect(lock.state == .locked(nil))
    }

    @Test("closing the prompt leaves it closed until a tap or a return")
    func noLoop() async {
        await vault.willAnswer(.no(.cancelled))
        let lock = LockController(vault: vault, clock: clock)
        await lock.start()
        // The prompt going away makes the app active again.
        await lock.sceneChanged(to: .inactive)
        await lock.sceneChanged(to: .active)
        await lock.sceneChanged(to: .active)
        #expect(lock.state == .locked(nil))
        #expect(await vault.prompts == 1)

        await lock.sceneChanged(to: .background)
        await lock.sceneChanged(to: .active)
        #expect(await vault.prompts == 2)

        await vault.willAnswer(.yes)
        await lock.unlock()
        #expect(lock.state == .unlocked(secret))
    }

    @Test("each kind of trouble says what it is", arguments: [
        (VaultError.cancelled, LockController.State.locked(nil)),
        (.refused, .locked(.notRecognised)),
        (.noPasscode, .locked(.noPasscode)),
        (.failed, .locked(.failed)),
        (.empty, .signedOut),
    ])
    func trouble(error: VaultError, expected: LockController.State) async {
        await vault.willAnswer(.no(error))
        let lock = LockController(vault: vault, clock: clock)
        await lock.start()
        #expect(lock.state == expected)
    }

    @Test("only one prompt at a time")
    func onePrompt() async {
        await vault.hold()
        let lock = LockController(vault: vault, clock: clock)
        async let first: Void = lock.start()
        await vault.promptAppears()
        #expect(lock.state == .unlocking)
        await lock.unlock()
        await lock.sceneChanged(to: .active)
        #expect(await vault.prompts == 1)
        await vault.answerNow()
        await first
        #expect(lock.state == .unlocked(secret))
    }

    @Test("an answer that comes after signing out opens nothing")
    func lateAnswer() async throws {
        await vault.hold()
        let lock = LockController(vault: vault, clock: clock)
        async let first: Void = lock.start()
        await vault.promptAppears()
        try await lock.signOut()
        await vault.answerNow()
        await first
        #expect(lock.state == .signedOut)
    }

    @Test("a prompt answered while already away does not leave the book open")
    func answeredAway() async {
        await vault.hold()
        let lock = LockController(vault: vault, clock: clock, delay: .immediately)
        async let first: Void = lock.start()
        await vault.promptAppears()
        await lock.sceneChanged(to: .background)
        await vault.answerNow()
        await first
        #expect(lock.state == .locked(nil))
    }

    @Test("a new sign-in is kept, then opened")
    func signIn() async throws {
        let empty = FakeVault()
        let lock = LockController(vault: empty, clock: clock)
        await lock.start()
        try await lock.signedIn(secret)
        #expect(lock.state == .unlocked(secret))
        #expect(await empty.secret == secret)
        #expect(await empty.prompts == 0)
    }

    @Test("a phone that cannot keep the sign-in does not get one")
    func cannotStore() async {
        let empty = FakeVault()
        await empty.willFailToStore(.noPasscode)
        let lock = LockController(vault: empty, clock: clock)
        await lock.start()
        await #expect(throws: VaultError.noPasscode) { try await lock.signedIn(secret) }
        #expect(lock.state == .signedOut)
    }

    @Test("signing out empties the vault, and shows it even if that fails")
    func signOut() async throws {
        let lock = await opened()
        await vault.willFailToErase(.failed)
        await #expect(throws: VaultError.failed) { try await lock.signOut() }
        #expect(lock.state == .signedOut)
        await vault.willFailToErase(nil)
        try await lock.signOut()
        #expect(await vault.secret == nil)
    }

    @Test("printing a state never prints what it holds")
    func quiet() async {
        let lock = await opened()
        #expect(!"\(lock.state)".contains("refresh"))
        #expect(!String(reflecting: lock.state).contains("refresh"))
    }
}
