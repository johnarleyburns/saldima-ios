// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What an account of shares is kept in.
public struct SecurityCard: Codable, Equatable, Hashable, Sendable {
    /// "NASDAQ". May be empty for a new one.
    public var market: String
    /// "ACME"
    public var code: String
    public var name: String

    public init(market: String = "", code: String = "", name: String = "") { (self.market, self.code, self.name) = (market, code, name) }
}

/// How many shares there are on a day, and what the oldest of them had cost.
public struct GetHolding: ToolCall, Equatable {
    public static let name = "get_holding"

    public let accountId: Guid
    public let day: Day
    /// "12.5" of them, for their cost.
    public let count: String?
    /// The currency of the cost.
    public let currency: String

    public init(_ accountId: Guid, day: Day, count: String?, currency: String) { (self.accountId, self.day, self.count, self.currency) = (accountId, day, count, currency) }

    public struct Reply: Codable, Equatable, Sendable {
        public let security: SecurityCard
        /// "33.333"
        public let held: String
        public let cost: Amount?
        /// The accounts that were used last time.
        public let money: Guid?
        public let income: Guid?

        public init(security: SecurityCard, held: String, cost: Amount?, money: Guid?, income: Guid?) {
            (self.security, self.held, self.cost, self.money, self.income) = (security, held, cost, money, income)
        }
    }
}

/// Shares bought or sold, a dividend, or a split.
public struct RecordTrade: ToolCall, Equatable {
    public static let name = "record_trade"

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case buy, sell, dividend, split
        /// Money that comes back out of what the shares had cost.
        case capital
        /// Counted as paid out by a fund that kept it.
        case distribution
    }

    /// Becomes the transaction's own, so sending it again changes nothing.
    public let id: Guid
    public let kind: Kind
    public let accountId: Guid
    public let day: Day
    public let description: String
    /// "12.5". For a split, how many there are afterwards.
    public let count: String
    /// For all of them, before the fee.
    public let amount: Amount?
    public let moneyId: Guid?
    public let fee: Amount?
    /// Nil when it is a part of the cost, or taken from the proceeds.
    public let feeAccountId: Guid?
    /// Of a sale, or of buying back what was sold without having it. A loss is negative.
    public let profit: Amount?
    /// Where the profit or the dividend is counted.
    public let incomeId: Guid?

    public init(
        id: Guid, kind: Kind, accountId: Guid, day: Day, description: String, count: String = "", amount: Amount? = nil, moneyId: Guid? = nil, fee: Amount? = nil,
        feeAccountId: Guid? = nil, profit: Amount? = nil, incomeId: Guid? = nil
    ) {
        (self.id, self.kind, self.accountId, self.day, self.description, self.count) = (id, kind, accountId, day, description, count)
        (self.amount, self.moneyId, self.fee, self.feeAccountId, self.profit, self.incomeId) = (amount, moneyId, fee, feeAccountId, profit, incomeId)
    }

    public typealias Reply = CreateEntry.Reply
}

/// Shares and funds as the book lists them, whether there are any in an account or not.
public struct ListSecurities: ToolCall, Equatable {
    public static let name = "list_securities"

    public init() {}

    public struct Security: Codable, Equatable, Hashable, Identifiable, Sendable {
        public var card: SecurityCard
        /// An ISIN or the like.
        public var isin: String
        /// How many parts one can be cut into.
        public var parts: Int64
        /// What desktop GnuCash shows instead of the code. Empty for none.
        public var symbol: String
        /// Accounts that are kept in it.
        public let accounts: Int
        public let prices: Int

        public var id: String { card.market + ":" + card.code }

        public init(card: SecurityCard, isin: String = "", parts: Int64 = 10_000, symbol: String = "", accounts: Int = 0, prices: Int = 0) {
            (self.card, self.isin, self.parts, self.symbol, self.accounts, self.prices) = (card, isin, parts, symbol, accounts, prices)
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let securities: [Security]

        public init(_ securities: [Security]) { self.securities = securities }
    }
}

/// Changes one everywhere in the book, or lists a new one.
public struct SaveSecurity: ToolCall, Equatable {
    public static let name = "save_security"

    /// Its market and symbol until now. Nil for a new one.
    public let old: SecurityCard?
    public let security: ListSecurities.Security

    public init(_ security: ListSecurities.Security, old: SecurityCard?) { (self.security, self.old) = (security, old) }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Takes one out with its prices. Not while an account is kept in it.
public struct RemoveSecurity: ToolCall, Equatable {
    public static let name = "remove_security"

    public let card: SecurityCard

    public init(_ card: SecurityCard) { self.card = card }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}
