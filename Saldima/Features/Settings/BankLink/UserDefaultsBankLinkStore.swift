// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// `UserDefaults`-backed `BankLinkStore`, one flat JSON-encoded array under
/// a single key -- the same small-local-state idiom this app already uses
/// for `AppPreferences.isSupporter` and the theme (`ThemeKeys`) prefs.
/// There's no existing precedent anywhere in this app for per-book local
/// metadata (the only book-scoped local state is the `receipts/` sibling
/// directory, keyed by filename, not a structured list), so links are
/// stored app-wide rather than invented a new per-book storage mechanism.
///
/// `UserDefaults` itself isn't `Sendable`, so unlike `SecurityKeychainStore`
/// this type never stores an instance of it as a property (which would fail
/// this `Sendable`-conforming struct's own strict-concurrency check) --
/// `.standard` is referenced fresh inside each call, the same way
/// `SupporterStore` already does for `AppPreferences.isSupporter`.
public struct UserDefaultsBankLinkStore: BankLinkStore {
    private let key: String

    public init(key: String = "saldima.bankLinks") {
        self.key = key
    }

    public func loadLinks() throws -> [BankLink] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return try JSONDecoder().decode([BankLink].self, from: data)
    }

    public func saveLinks(_ links: [BankLink]) throws {
        let data = try JSONEncoder().encode(links)
        UserDefaults.standard.set(data, forKey: key)
    }
}
