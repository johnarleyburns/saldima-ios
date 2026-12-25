// SPDX-License-Identifier: AGPL-3.0-only
import Synchronization

import SaldimaBook
import SaldimaCore

/// In-memory `BankLinkStore`. Never use outside tests.
public final class FakeBankLinkStore: BankLinkStore, Sendable {
    private let storage: Mutex<[BankLink]>

    public init(initial: [BankLink] = []) {
        storage = Mutex(initial)
    }

    public func loadLinks() throws -> [BankLink] {
        storage.withLock { $0 }
    }

    public func saveLinks(_ links: [BankLink]) throws {
        storage.withLock { $0 = links }
    }
}
