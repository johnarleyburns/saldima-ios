// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

public actor FakeKeychain: Keychain {
    public private(set) var prompts = 0
    public private(set) var plainSlot: Data?
    private var guardedSlot: Data?
    private var hasPasscode = true
    private var plainFails = false

    public init() {}

    public func setPasscode(_ on: Bool) {
        hasPasscode = on
        // iOS drops what the passcode was guarding.
        if !on { guardedSlot = nil }
    }

    public func setPlainFails(_ fails: Bool) { plainFails = fails }

    public func canGuard() -> Bool { hasPasscode }

    public func setGuarded(_ data: Data) throws {
        guard hasPasscode else { throw VaultError.noPasscode }
        guardedSlot = data
    }

    public func guarded() throws -> Data {
        prompts += 1
        guard let guardedSlot else { throw VaultError.empty }
        return guardedSlot
    }

    public func setPlain(_ data: Data) throws {
        if plainFails { throw VaultError.failed }
        plainSlot = data
    }

    public func plain() -> Data? { plainSlot }

    public func eraseAll() {
        guardedSlot = nil
        plainSlot = nil
    }
}
