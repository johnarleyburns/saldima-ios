// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaBook
import SaldimaCore

/// Scriptable `BankLinkService`. Never use outside tests -- no test
/// anywhere makes a real network call to SimpleFIN.
public final class FakeBankLinkService: BankLinkService, Sendable {
    private struct State: Sendable {
        var accessURL = URL(string: "https://user:pass@bridge.simplefin.org/simplefin")!
        var claimError: BankLinkServiceError?
        var accounts: [SimplefinAccount] = []
        var accountsError: BankLinkServiceError?
        var claimedSetupTokens: [String] = []
        var fetchedAccessURLs: [URL] = []
    }

    private let state = Mutex(State())

    public init() {}

    public func setClaimResult(accessURL: URL) {
        state.withLock {
            $0.accessURL = accessURL
            $0.claimError = nil
        }
    }

    public func setClaimError(_ error: BankLinkServiceError) {
        state.withLock { $0.claimError = error }
    }

    public func setAccounts(_ accounts: [SimplefinAccount]) {
        state.withLock {
            $0.accounts = accounts
            $0.accountsError = nil
        }
    }

    public func setAccountsError(_ error: BankLinkServiceError) {
        state.withLock { $0.accountsError = error }
    }

    public var claimedSetupTokens: [String] {
        state.withLock { $0.claimedSetupTokens }
    }

    public var fetchedAccessURLs: [URL] {
        state.withLock { $0.fetchedAccessURLs }
    }

    public func claimSetupToken(_ setupToken: String) async throws -> URL {
        let (accessURL, error): (URL, BankLinkServiceError?) = state.withLock {
            $0.claimedSetupTokens.append(setupToken)
            return ($0.accessURL, $0.claimError)
        }
        if let error { throw error }
        return accessURL
    }

    public func fetchAccounts(accessURL: URL) async throws -> [SimplefinAccount] {
        let (accounts, error): ([SimplefinAccount], BankLinkServiceError?) = state.withLock {
            $0.fetchedAccessURLs.append(accessURL)
            return ($0.accounts, $0.accountsError)
        }
        if let error { throw error }
        return accounts
    }
}
