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
        var bankKeys: any BankKeys = BankKeychain()
        var books = URL.applicationSupportDirectory.appending(path: "Books", directoryHint: .isDirectory)
        var vault: any SecretVault = GuardedVault(keychain: keychain, cryptography: cryptography)
        var transport: any HTTPTransport = URLSessionTransport()
        var assistantSecret: any AssistantSecret = AssistantKeychain()
        var quoteSecret: any AssistantSecret = QuoteKeychain()
        var germanBanks = FinTSRegistration.number(from: Bundle.main.object(forInfoDictionaryKey: "SaldimaGermanBanks") as? String ?? "")
        var tips: any TipStore = AppStoreTips()
        var clock = SystemClock()
        #if DEBUG
        if TapTestBook.isWanted {
            clock = TapTestBook.clock
            (books, vault) = (TapTestBook.folder(), TapTestVault())
            (germanBanks, bankKeys) = (TapTestGermanBank.registration, TapTestGermanBank.Keys())
            (transport, assistantSecret, quoteSecret) = (TapTestAssistant(), TapTestAssistant.Secret(), TapTestAssistant.Secret())
            tips = TapTestTips()
        }
        #endif
        // The Keychain outlives a deleted app. Without a folder this is a new
        // installation, so whatever is left there belongs to no book.
        if !FileManager.default.fileExists(atPath: books.path) {
            BankKeychain.texts.forgetAll()
            BackupKeychain.texts.forgetAll()
            AssistantKeychain.texts.forgetAll()
            QuoteKeychain.texts.forgetAll()
        }
        Task { await keychain.eraseOldApp() }
        AppStoreTips.listen()
        let stored = UserDefaults.standard.object(forKey: SettingsKeys.lockDelay) as? Int
        model = AppModel(
            parts: AppParts(
                books: PhoneBooks(root: books),
                transport: transport,
                bankKeys: bankKeys,
                vault: vault,
                files: DiskCacheFiles(),
                outsideFile: FilesOutsideFile(),
                backupFolder: FilesBackupFolder(),
                backupPassword: BackupKeychain(),
                assistantSecret: assistantSecret,
                quoteSecret: quoteSecret,
                pause: { try? await Task.sleep(for: .seconds(1.3)) },
                pages: PdfPages(),
                germanBanks: germanBanks,
                germanBankList: Bundle.main.url(forResource: "GermanBanks", withExtension: "gz").flatMap { try? Data(contentsOf: $0) }.map(GermanBankList.init) ?? GermanBankList(),
                wait: { try await Task.sleep(for: .seconds($0)) },
                apple: AppleCloudAssistant.ifOffered,
                help: .ofThisApp,
                cryptography: cryptography,
                clock: clock,
                tips: tips
            ),
            sourceCommit: Bundle.main.object(forInfoDictionaryKey: "SaldimaSourceCommit") as? String ?? "",
            lockDelay: stored.flatMap(LockDelay.init) ?? .standard
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(appearance.scheme)
                // A book counts its days like GnuCash does, so a date picker has to as well.
                .environment(\.calendar, WhenText.bookCalendar)
        }
    }
}

enum SettingsKeys {
    static let lockDelay = "saldima.lockDelay"
}
