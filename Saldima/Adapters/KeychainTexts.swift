// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Security

import SaldimaCore
import SaldimaPresentation

/// Secret texts under one name each. Like the book's key they stay on this phone,
/// out of every backup, and go when the passcode is removed.
struct KeychainTexts: Sendable {
    private struct Failure: Error {}

    let service: String

    func keep(_ text: String, as name: String) throws {
        SecItemDelete(query(name))
        let status = SecItemAdd(query(name, [
            kSecAttrAccessible: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            kSecValueData: Data(text.utf8),
        ]), nil)
        guard status == errSecSuccess else { throw Failure() }
    }

    func text(_ name: String) throws -> String? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query(name, [kSecReturnData: true]), &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Failure() }
        return String(decoding: data, as: UTF8.self)
    }

    func forget(_ name: String) throws {
        let status = SecItemDelete(query(name))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure() }
    }

    func forgetAll() {
        SecItemDelete([
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecUseDataProtectionKeychain: true,
        ] as CFDictionary)
    }

    private func query(_ name: String, _ more: [CFString: Any] = [:]) -> CFDictionary {
        let base: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: name,
            kSecUseDataProtectionKeychain: true,
        ]
        return base.merging(more) { $1 } as CFDictionary
    }
}

/// The addresses that read a bank.
actor BankKeychain: BankKeys {
    static let texts = KeychainTexts(service: "guru.parso.saldima.banks")

    func keep(_ address: String, for connection: Guid) throws { try Self.texts.keep(address, as: connection.rawValue) }
    func address(for connection: Guid) throws -> String? { try Self.texts.text(connection.rawValue) }
    func forget(_ connection: Guid) throws { try Self.texts.forget(connection.rawValue) }
}

/// The password for backups.
actor BackupKeychain: BackupPassword {
    static let texts = KeychainTexts(service: "guru.parso.saldima.backup")

    func keep(_ password: String) throws { try Self.texts.keep(password, as: "password") }
    func password() throws -> String? { try Self.texts.text("password") }
    func forget() throws { try Self.texts.forget("password") }
}

/// The person's own key for an assistant.
actor AssistantKeychain: AssistantSecret {
    static let texts = KeychainTexts(service: "guru.parso.saldima.assistant")

    func keep(_ text: String) throws { try Self.texts.keep(text, as: "assistant") }
    func text() throws -> String? { try Self.texts.text("assistant") }
    func forget() throws { try Self.texts.forget("assistant") }
}

/// The person's own key for online prices.
actor QuoteKeychain: AssistantSecret {
    static let texts = KeychainTexts(service: "guru.parso.saldima.quotes")

    func keep(_ text: String) throws { try Self.texts.keep(text, as: "quotes") }
    func text() throws -> String? { try Self.texts.text("quotes") }
    func forget() throws { try Self.texts.forget("quotes") }
}
