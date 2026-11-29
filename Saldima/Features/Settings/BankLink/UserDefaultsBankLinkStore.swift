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
public struct UserDefaultsBankLinkStore: BankLinkStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "saldima.bankLinks") {
        self.defaults = defaults
        self.key = key
    }

    public func loadLinks() throws -> [BankLink] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return try JSONDecoder().decode([BankLink].self, from: data)
    }

    public func saveLinks(_ links: [BankLink]) throws {
        let data = try JSONEncoder().encode(links)
        defaults.set(data, forKey: key)
    }
}
