// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// Plain (non-secret) local storage for the `BankLink` list -- the
/// Keychain only ever holds the Access URL itself. Tests inject
/// `SaldimaTestKit`'s `FakeBankLinkStore`; the real implementation lives
/// in the app target, following this app's existing small-local-state
/// idiom (`AppPreferences`/`ThemeKeys`'s own `UserDefaults` use).
public protocol BankLinkStore: Sendable {
    func loadLinks() throws -> [BankLink]
    func saveLinks(_ links: [BankLink]) throws
}
