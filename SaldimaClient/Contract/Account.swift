// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Works without paying, like everything in this file.
public struct GetSubscription: ToolCall, Equatable {
    public static let name = "get_subscription"

    public init() {}

    public typealias Reply = Subscription
}

public struct RedeemAppStorePurchase: ToolCall, Equatable {
    public static let name = "redeem_app_store_purchase"

    /// StoreKit's `Transaction.id`, in digits.
    public let transactionId: String

    public init(transactionId: String) {
        self.transactionId = transactionId
    }

    public typealias Reply = Subscription
}

public struct Subscription: Codable, Equatable, Sendable {
    /// True when the book can be used.
    public let access: Bool
    public let source: Source
    public let status: String
    public let renewsAt: Instant?
    public let willRenew: Bool?
    public let manage: Manage?
    /// Handed to StoreKit, so the server can tell whose purchase it is.
    public let appAccountToken: UUID
    public let productIds: [String]

    public init(
        access: Bool,
        source: Source,
        status: String,
        renewsAt: Instant? = nil,
        willRenew: Bool? = nil,
        manage: Manage? = nil,
        appAccountToken: UUID,
        productIds: [String]
    ) {
        self.access = access
        self.source = source
        self.status = status
        self.renewsAt = renewsAt
        self.willRenew = willRenew
        self.manage = manage
        self.appAccountToken = appAccountToken
        self.productIds = productIds
    }

    public enum Source: String, OpenWord {
        case apple
        case stripe
        case none
        case ungated
        case unknown
    }

    /// Where the person can change or end it.
    public enum Manage: String, OpenWord {
        case apple
        case web
        case unknown
    }
}

/// A link that downloads the whole book, once.
public struct CreateExportLink: ToolCall, Equatable {
    public static let name = "create_export_link"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let url: URL
        public let expiresAt: Instant
        public let filename: String

        public init(url: URL, expiresAt: Instant, filename: String) {
            self.url = url
            self.expiresAt = expiresAt
            self.filename = filename
        }
    }
}

public struct DeleteSaldimaAccount: ToolCall, Equatable {
    public static let name = "delete_saldima_account"

    /// The server wants the word typed out.
    public let confirm = "DELETE"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let purgeAfter: Instant
        /// True when the person still has to cancel with Apple.
        public let appleSubscriptionActive: Bool

        public init(purgeAfter: Instant, appleSubscriptionActive: Bool) {
            self.purgeAfter = purgeAfter
            self.appleSubscriptionActive = appleSubscriptionActive
        }
    }
}
