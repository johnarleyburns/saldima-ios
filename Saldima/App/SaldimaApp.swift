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
        let bankKeys = BankKeychain()
        var books = URL.applicationSupportDirectory.appending(path: "Books", directoryHint: .isDirectory)
        var vault: any SecretVault = GuardedVault(keychain: keychain, cryptography: cryptography)
        #if DEBUG
        if TapTestBook.isWanted { (books, vault) = (TapTestBook.folder(), TapTestVault()) }
        #endif
        // The Keychain outlives a deleted app. Without a folder this is a new
        // installation, so whatever is left there belongs to no book.
        if !FileManager.default.fileExists(atPath: books.path) {
            BankKeychain.texts.forgetAll()
            BackupKeychain.texts.forgetAll()
            AssistantKeychain.texts.forgetAll()
        }
        Task { await keychain.eraseOldApp() }
        let stored = UserDefaults.standard.object(forKey: SettingsKeys.lockDelay) as? Int
        model = AppModel(
            parts: AppParts(
                books: PhoneBooks(root: books),
                transport: URLSessionTransport(),
                bankKeys: bankKeys,
                vault: vault,
                files: DiskCacheFiles(),
                outsideFile: FilesOutsideFile(),
                backupFolder: FilesBackupFolder(),
                backupPassword: BackupKeychain(),
                assistantSecret: AssistantKeychain(),
                pages: PdfPages(),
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
}
