// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The App Store, as far as this app needs it. The adapter lives in the app.
public protocol Store: Sendable {
    /// The ones it knows, in no particular order.
    func products(_ ids: [String]) async throws -> [StoreProduct]
    /// Shows Apple's own sheet. `account` ties the purchase to this Saldima account.
    func buy(_ productId: String, for account: UUID) async throws -> StoreOutcome
    /// Paid for, and not finished: the app closed, or the server had not said yes.
    func unfinished() async -> [StorePurchase]
    /// Asks Apple for what this Apple Account has. It may ask for the password.
    func owned() async throws -> [StorePurchase]
    /// Renewals, approvals by a parent, and purchases made elsewhere.
    func updates() -> AsyncStream<StorePurchase>
    /// Tells Apple that the person has what they paid for. Not before then.
    func finish(_ purchase: StorePurchase) async
}

public struct StoreProduct: Equatable, Identifiable, Sendable {
    public enum Period: Sendable {
        case month, year
    }

    public let id: String
    /// Apple's own text, in the person's currency. Never written by us.
    public let price: String
    public let period: Period

    public init(id: String, price: String, period: Period) {
        self.id = id
        self.price = price
        self.period = period
    }
}

public struct StorePurchase: Equatable, Hashable, Sendable {
    /// StoreKit's `Transaction.id`, in digits.
    public let transactionId: String
    /// The Saldima account it was made for. Nil when Apple does not say.
    public let account: UUID?

    public init(transactionId: String, account: UUID?) {
        self.transactionId = transactionId
        self.account = account
    }
}

public enum StoreOutcome: Equatable, Sendable {
    case bought(StorePurchase)
    /// Waiting for a parent, or for the bank.
    case pending
    case cancelled
}
