// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// SimpleFIN Bridge's own protocol (verified live against simplefin.org /
/// beta-bridge, not guessed): a one-time base64 Setup Token decodes to a
/// claim URL; one `POST` claims it and returns a permanent Access URL
/// (HTTP Basic Auth baked into the URL's own userinfo); `GET
/// {accessURL}/accounts?version=2` then returns every linked account and
/// its transactions. Bring-your-own-credentials -- the end user pays
/// SimpleFIN directly, so this app never pays per user. `claimSetupToken`
/// and `fetchAccounts` are the only two calls this app ever makes to
/// SimpleFIN, and only from inside a user-tapped action: linking a bank
/// account, or tapping "Sync now" on an existing one. There is no
/// background sync of any kind.
///
/// Tests inject `SaldimaTestKit`'s `FakeBankLinkService`; the real
/// `URLSession`-backed implementation lives in the app target.
public protocol BankLinkService: Sendable {
    /// Decodes and claims a one-time Setup Token, returning the permanent
    /// Access URL. A Setup Token can only be claimed once -- the caller
    /// must keep the returned Access URL (in a `KeychainStore`), since
    /// there's no way to re-claim it.
    func claimSetupToken(_ setupToken: String) async throws -> URL

    /// Every account on this connection, each with its own transactions.
    /// SimpleFIN rate-limits to 24 requests/day per connection; callers
    /// decide when this runs (only ever a user-tapped "Sync now").
    func fetchAccounts(accessURL: URL) async throws -> [SimplefinAccount]
}

/// One linked bank account as SimpleFIN reports it. SimpleFIN has no
/// account-type field at all (no checking/savings/credit-card
/// distinction) -- which Saldima account it becomes is entirely this
/// app's own `BankLink` mapping, restricted to BANK-type targets this
/// round (bank accounts only; no credit-card linking).
public struct SimplefinAccount: Sendable, Hashable, Codable {
    public let id: String
    public let name: String
    public let balance: String
    public let transactions: [SimplefinTransaction]

    public init(id: String, name: String, balance: String, transactions: [SimplefinTransaction]) {
        self.id = id
        self.name = name
        self.balance = balance
        self.transactions = transactions
    }
}

/// One SimpleFIN transaction. `amount` is a signed decimal string,
/// positive = deposit -- already `ImportRow.amount`'s own documented
/// convention, so the mapper in `ImportSimplefin.swift` never flips its
/// sign. `posted` is Unix seconds, `0` while the transaction is still
/// pending; V1 scope only maps rows where `posted != 0`.
public struct SimplefinTransaction: Sendable, Hashable, Codable {
    public let id: String
    public let description: String
    public let amount: String
    public let posted: Int64

    public init(id: String, description: String, amount: String, posted: Int64) {
        self.id = id
        self.description = description
        self.amount = amount
        self.posted = posted
    }
}

public enum BankLinkServiceError: Error, Equatable, Sendable {
    case invalidSetupToken
    case claimFailed(statusCode: Int)
    case invalidResponse
    case accountsFetchFailed(statusCode: Int)
}

/// A SimpleFIN Setup Token is base64 of the claim URL itself -- nothing
/// more. Pure and portable so it's unit-tested on Linux; the real
/// `BankLinkService` (app target only, no `Security`/`URLSession` here)
/// calls this before ever making a network call.
public func decodeSimplefinSetupToken(_ setupToken: String) -> URL? {
    let trimmed = setupToken.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          let data = Data(base64Encoded: trimmed),
          let claimURLString = String(data: data, encoding: .utf8),
          let url = URL(string: claimURLString),
          let scheme = url.scheme, scheme == "https" || scheme == "http",
          url.host != nil
    else {
        return nil
    }
    return url
}

private struct SimplefinAccountsResponse: Decodable {
    let accounts: [SimplefinAccount]
}

/// Decodes SimpleFIN's `GET /accounts?version=2` response body. Pure and
/// portable so it's unit-tested on Linux against a fixture; the real
/// `BankLinkService` just hands this the bytes it got back.
public func decodeSimplefinAccountsResponse(_ data: Data) throws -> [SimplefinAccount] {
    do {
        return try JSONDecoder().decode(SimplefinAccountsResponse.self, from: data).accounts
    } catch {
        throw BankLinkServiceError.invalidResponse
    }
}
