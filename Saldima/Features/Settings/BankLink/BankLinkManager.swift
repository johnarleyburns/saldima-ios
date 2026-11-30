// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaCore

/// Owns this device's SimpleFIN connections and bank-account links. Thin
/// orchestration only, mirroring `BookSession`'s own style: the real
/// decisions (what a Setup Token decodes to, whether removing a link
/// orphans its connection) are pure `SaldimaCore` functions, unit-tested
/// there; this class just wires the protocols together and maps errors to
/// messages, the same division `BookSession` already draws against
/// `BookStore`.
@MainActor
@Observable
final class BankLinkManager {
    private(set) var links: [BankLink] = []
    var lastError: String?

    private let service: any BankLinkService
    private let keychain: any KeychainStore
    private let store: any BankLinkStore

    init(
        service: any BankLinkService = URLSessionBankLinkService(),
        keychain: any KeychainStore = SecurityKeychainStore(),
        store: any BankLinkStore = UserDefaultsBankLinkStore()
    ) {
        self.service = service
        self.keychain = keychain
        self.store = store
        refresh()
    }

    func refresh() {
        do {
            links = try store.loadLinks()
        } catch {
            lastError = "Couldn't load your linked bank accounts."
        }
    }

    /// Claims a one-time Setup Token and returns the new connection id plus
    /// every SimpleFIN account under it, ready to pick targets for. The
    /// Access URL is saved to the Keychain immediately, before the user
    /// has picked anything: SimpleFIN's claim is one-time, so there's no
    /// way to re-claim it if the user backs out of the picker.
    @discardableResult
    func claim(setupToken: String) async -> (connectionId: String, accounts: [SimplefinAccount])? {
        do {
            let accessURL = try await service.claimSetupToken(setupToken)
            let connectionId = UUID().uuidString
            try keychain.save(accessURL.absoluteString, for: connectionId)
            let accounts = try await service.fetchAccounts(accessURL: accessURL)
            return (connectionId, accounts)
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    /// Call when the user backs out of the claim flow without linking any
    /// account from a freshly claimed connection, so its Access URL
    /// doesn't linger in the Keychain unused.
    func discardConnectionIfUnused(_ connectionId: String) {
        guard !links.contains(where: { $0.connectionId == connectionId }) else { return }
        try? keychain.delete(for: connectionId)
    }

    func addLink(connectionId: String, account: SimplefinAccount, targetAccountGuid: Guid) {
        let link = BankLink(
            id: UUID().uuidString,
            connectionId: connectionId,
            simplefinAccountId: account.id,
            label: account.name,
            targetAccountGuid: targetAccountGuid
        )
        links.append(link)
        persist()
    }

    /// Fetches this link's connection fresh from SimpleFIN and maps the one
    /// SimpleFIN account matching `link.simplefinAccountId`'s transactions
    /// into an `ImportResult`, ready for `ImportStatementView`'s existing
    /// category-mapping/duplicate-preview/commit screen. Only ever called
    /// from a user tap on "Sync now" -- there is no background sync of any
    /// kind, mirroring `claim`'s own one-call-per-user-action discipline.
    func syncNow(_ link: BankLink) async -> ImportResult? {
        do {
            guard let accessURLString = try keychain.load(for: link.connectionId),
                  let accessURL = URL(string: accessURLString)
            else {
                lastError = "Couldn't find this bank account's saved connection. Try unlinking and linking it again."
                return nil
            }
            let accounts = try await service.fetchAccounts(accessURL: accessURL)
            guard let account = accounts.first(where: { $0.id == link.simplefinAccountId }) else {
                lastError = "SimpleFIN no longer reports this account. Try unlinking and linking it again."
                return nil
            }
            lastError = nil
            return mapSimplefinTransactions(account.transactions)
        } catch {
            lastError = Self.message(for: error)
            return nil
        }
    }

    func unlink(_ link: BankLink) {
        let result = removeBankLink(link.id, from: links)
        links = result.remaining
        persist()
        if let orphanedConnectionId = result.orphanedConnectionId {
            try? keychain.delete(for: orphanedConnectionId)
        }
    }

    private func persist() {
        do {
            try store.saveLinks(links)
        } catch {
            lastError = "Couldn't save your linked bank accounts."
        }
    }

    private static func message(for error: Error) -> String {
        switch error {
        case BankLinkServiceError.invalidSetupToken:
            return "That setup token doesn't look right. Copy it again from your bank's SimpleFIN setup page."
        case BankLinkServiceError.claimFailed:
            return "Couldn't claim that setup token -- it may have already been used. Setup tokens only work once."
        case BankLinkServiceError.accountsFetchFailed:
            return "Couldn't reach SimpleFIN. Try again in a moment."
        case BankLinkServiceError.invalidResponse:
            return "SimpleFIN returned something this app couldn't understand."
        case KeychainStoreError.encodingFailed, KeychainStoreError.unexpectedStatus:
            return "Couldn't save that connection securely on this device."
        default:
            return error.localizedDescription
        }
    }
}
