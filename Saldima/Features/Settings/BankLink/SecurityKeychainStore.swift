// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Security

import SaldimaCore

/// `Security`-framework-backed `KeychainStore`. The only file in this app
/// that imports `Security`. Items are generic-password entries scoped to
/// a fixed `service`, keyed by the caller's own `key` (a connection id for
/// the SimpleFIN Access URL). Every call here is synchronous and runs only
/// on the thread that called it -- there is no caching and no background
/// read: the Access URL is only ever decrypted while the user is actively
/// tapping "Link a bank account" or "Sync now".
public struct SecurityKeychainStore: KeychainStore {
    private let service: String

    public init(service: String = "guru.parso.saldima.banklink") {
        self.service = service
    }

    public func save(_ value: String, for key: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainStoreError.encodingFailed
        }
        let query = baseQuery(for: key)
        if SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess {
            let attributes: [String: Any] = [kSecValueData as String: data]
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard status == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(status)
            }
            return
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    public func load(for key: String) throws -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.encodingFailed
        }
        return value
    }

    public func delete(for key: String) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    private func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }
}
