// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Security

import SaldimaCore
import SaldimaPresentation

/// Keeps the addresses that read a bank. Like the book's key they stay on this
/// phone, out of every backup, and go when the passcode is removed.
actor BankKeychain: BankKeys {
    private struct Failure: Error {}

    private static let service = "guru.parso.saldima.banks"

    func keep(_ address: String, for connection: Guid) throws {
        SecItemDelete(Self.query(connection))
        let status = SecItemAdd(Self.query(connection, [
            kSecAttrAccessible: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            kSecValueData: Data(address.utf8),
        ]), nil)
        guard status == errSecSuccess else { throw Failure() }
    }

    func address(for connection: Guid) throws -> String? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(Self.query(connection, [kSecReturnData: true]), &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Failure() }
        return String(decoding: data, as: UTF8.self)
    }

    func forget(_ connection: Guid) throws {
        let status = SecItemDelete(Self.query(connection))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure() }
    }

    static func eraseAll() {
        SecItemDelete([
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecUseDataProtectionKeychain: true,
        ] as CFDictionary)
    }

    private static func query(_ connection: Guid, _ more: [CFString: Any] = [:]) -> CFDictionary {
        let base: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: connection.rawValue,
            kSecUseDataProtectionKeychain: true,
        ]
        return base.merging(more) { $1 } as CFDictionary
    }
}
