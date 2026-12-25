// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation

@main
struct SaldimaApp: App {
    @State private var model: AppModel
    @AppStorage(ThemeKeys.appearance) private var appearance = AppearanceChoice.system

    init() {
        let cryptography = SystemCryptography()
        let keychain = SystemKeychain()
        Task { await keychain.eraseOldApp() }
        let stored = UserDefaults.standard.object(forKey: SettingsKeys.lockDelay) as? Int
        model = AppModel(
            parts: AppParts(
                books: PhoneBooks(root: .applicationSupportDirectory.appending(path: "Books", directoryHint: .isDirectory)),
                vault: GuardedVault(keychain: keychain, cryptography: cryptography),
                files: DiskCacheFiles(),
                cryptography: cryptography,
                clock: SystemClock()
            ),
            sourceCommit: Bundle.main.object(forInfoDictionaryKey: "SaldimaSourceCommit") as? String ?? "",
            lockDelay: stored.flatMap(LockDelay.init) ?? .standard
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(appearance.scheme)
        }
    }
}

enum SettingsKeys {
    static let lockDelay = "saldima.lockDelay"
    static let assistant = "saldima.assistant"
}
