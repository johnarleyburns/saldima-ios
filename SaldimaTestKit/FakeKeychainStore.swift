// SPDX-License-Identifier: AGPL-3.0-only
import Synchronization

import SaldimaCore

/// In-memory `KeychainStore`. Never use outside tests.
public final class FakeKeychainStore: KeychainStore, Sendable {
    private let storage: Mutex<[String: String]>

    public init(initial: [String: String] = [:]) {
        storage = Mutex(initial)
    }

    public func save(_ value: String, for key: String) throws {
        storage.withLock { $0[key] = value }
    }

    public func load(for key: String) throws -> String? {
        storage.withLock { $0[key] }
    }

    public func delete(for key: String) throws {
        storage.withLock { _ = $0.removeValue(forKey: key) }
    }
}
