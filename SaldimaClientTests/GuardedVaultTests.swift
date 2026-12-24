// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaTestKit

@Suite("The vault")
struct GuardedVaultTests {
    private let keychain = FakeKeychain()
    private let vault: GuardedVault
    private let first = Secret(refreshToken: "token-one", cacheKey: Data(repeating: 1, count: 32))

    init() {
        vault = GuardedVault(keychain: keychain, cryptography: FakeCryptography())
    }

    @Test("gives back what it was given, for one prompt")
    func roundTrip() async throws {
        #expect(await !vault.isFilled())
        try await vault.store(first)
        #expect(await vault.isFilled())
        #expect(await keychain.prompts == 0)
        #expect(try await vault.open() == first)
        #expect(await keychain.prompts == 1)
    }

    @Test("renewing never prompts, and the token is never readable without the key")
    func renew() async throws {
        try await vault.store(first)
        var second = first
        second.refreshToken = "token-two"
        try await vault.renew(second)
        #expect(await keychain.prompts == 0)
        let slot = try #require(await keychain.plainSlot)
        #expect(slot.range(of: Data("token".utf8)) == nil)
        #expect(try await vault.open() == second)
    }

    @Test("a renewal that fails leaves the old token")
    func renewFails() async throws {
        try await vault.store(first)
        await keychain.setPlainFails(true)
        await #expect(throws: VaultError.failed) {
            try await vault.renew(Secret(refreshToken: "token-two", cacheKey: first.cacheKey))
        }
        #expect(try await vault.open() == first)
    }

    @Test("a renewal that arrives after signing out keeps nothing")
    func renewAfterErase() async throws {
        try await vault.store(first)
        try await vault.erase()
        await #expect(throws: VaultError.empty) { try await vault.renew(first) }
        #expect(await !vault.isFilled())
    }

    @Test("a sign-in cut off halfway is cleared, not kept broken")
    func halfway() async throws {
        try await vault.store(first)
        try await keychain.setGuarded(Data(repeating: 9, count: 32))
        await #expect(throws: VaultError.empty) { try await vault.open() }
        #expect(await !vault.isFilled())
    }

    @Test("without a passcode nothing is kept, and removing it ends the sign-in")
    func passcode() async throws {
        try await vault.store(first)
        await keychain.setPasscode(false)
        await #expect(throws: VaultError.empty) { try await vault.open() }
        #expect(await !vault.canStore())
        await #expect(throws: VaultError.noPasscode) { try await vault.store(first) }
    }
}
