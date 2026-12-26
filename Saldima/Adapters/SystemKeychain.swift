// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import LocalAuthentication
import Security

import SaldimaClient
import SaldimaCore

/// Both slots stay on this phone, out of every backup, and disappear when the
/// passcode is removed.
actor SystemKeychain: Keychain {
    private enum Slot: String {
        case guarded = "key"
        case plain = "token"
    }

    private static let service = "guru.parso.saldima.session"
    /// Where the standalone app, before December 2026, kept bank addresses.
    private static let oldService = "guru.parso.saldima.banklink"

    /// A leftover secret nothing uses any more.
    func eraseOldApp() {
        SecItemDelete([
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.oldService,
        ] as CFDictionary)
    }

    func canGuard() -> Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    func setGuarded(_ data: Data) throws {
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
        else { throw VaultError.failed }
        SecItemDelete(Self.query(.guarded))
        try check(SecItemAdd(Self.query(.guarded, [
            kSecAttrAccessControl: access, kSecValueData: data,
        ]), nil))
    }

    func guarded() async throws -> Data {
        // The call waits for the person, so it must not hold a thread that other
        // work needs.
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let context = LAContext()
                context.localizedReason = say("Open your book")
                let query = Self.query(.guarded, [
                    kSecReturnData: true, kSecUseAuthenticationContext: context,
                ])
                var found: CFTypeRef?
                let status = SecItemCopyMatching(query, &found)
                if status == errSecSuccess, let data = found as? Data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: Self.error(for: status))
                }
            }
        }
    }

    func setPlain(_ data: Data) throws {
        let change = [kSecValueData: data] as CFDictionary
        let status = SecItemUpdate(Self.query(.plain), change)
        guard status == errSecItemNotFound else { return try check(status) }
        try check(SecItemAdd(Self.query(.plain, [
            kSecAttrAccessible: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, kSecValueData: data,
        ]), nil))
    }

    func plain() throws -> Data? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(Self.query(.plain, [kSecReturnData: true]), &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return found as? Data
    }

    func eraseAll() throws {
        for slot in [Slot.plain, .guarded] {
            let status = SecItemDelete(Self.query(slot))
            if status != errSecItemNotFound { try check(status) }
        }
    }

    private static func query(_ slot: Slot, _ more: [CFString: Any] = [:]) -> CFDictionary {
        let base: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: slot.rawValue,
            kSecUseDataProtectionKeychain: true,
        ]
        return base.merging(more) { $1 } as CFDictionary
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw Self.error(for: status) }
    }

    private static func error(for status: OSStatus) -> VaultError {
        switch status {
        case errSecUserCanceled: .cancelled
        case errSecAuthFailed: .refused
        case errSecItemNotFound: .empty
        default: .failed
        }
    }
}
