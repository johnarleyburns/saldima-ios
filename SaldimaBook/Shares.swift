// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A share or a fund that an account can be kept in.
public struct Security: Equatable, Sendable {
    /// "NASDAQ", or any other word for where it is traded.
    public let market: String
    public let code: String
    public let name: String
    public let isFund: Bool

    public init(market: String, code: String, name: String, isFund: Bool) { (self.market, self.code, self.name, self.isFund) = (market, code, name, isFund) }

    var ref: CommodityRef { .init(space: market, id: code) }
}

/// Something that happened to shares. Amounts are in the currency of the account that pays or is paid.
public struct Trade: Sendable {
    public enum Kind: String, Sendable {
        case buy = "Buy", sell = "Sell", dividend = "Dividend", split = "Split"
    }

    public struct Part: Sendable {
        public let account: Guid
        public let amount: Money

        public init(account: Guid, amount: Money) { (self.account, self.amount) = (account, amount) }
    }

    public let id: Guid
    public let kind: Kind
    public let date: String
    public let description: String
    public let shares: Guid
    /// How many. For a split, how many more, or fewer when it is negative.
    public let quantity: Money
    /// What they cost or brought, with a fee that belongs to that.
    public let amount: Money
    public let money: Guid?
    /// Nil when the fee is a part of the cost, or takes from the proceeds.
    public let fee: Part?
    /// The profit and where it is counted, or the dividend. A loss is negative.
    public let income: Part?
    public let price: Money?

    public init(
        id: Guid, kind: Kind, date: String, description: String, shares: Guid, quantity: Money, amount: Money, money: Guid?, fee: Part? = nil, income: Part? = nil,
        price: Money? = nil
    ) {
        (self.id, self.kind, self.date, self.description, self.shares) = (id, kind, date, description, shares)
        (self.quantity, self.amount, self.money, self.fee, self.income, self.price) = (quantity, amount, money, fee, income, price)
    }
}

/// What is left of what was bought, the oldest first.
public struct Holding: Sendable {
    private static let small: Int128 = 1_000_000
    private struct Lot {
        var count: Int128, cost: Int128
    }

    private var lots: [Lot] = []
    /// Nil when something was bought in more than one currency.
    public private(set) var currency: String?
    private var isMixed = false

    private static func number(_ amount: Money, _ scale: Int128) -> Int128 { Int128(amount.num) * scale / Int128(amount.denom) }

    public var count: Money { (try? Money(num: Int64(clamping: lots.reduce(0) { $0 + $1.count }), denom: Int64(Self.small)).normalized()) ?? .zero }

    /// Half a cent goes to the even one.
    private static func share(_ whole: Int128, _ part: Int128, of count: Int128) -> Int128 {
        guard count > 0 else { return 0 }
        let product = whole.magnitude * part.magnitude, all = count.magnitude, cents = product / all, rest = product % all, gap = all - rest
        let rounded = Int128(rest > gap || rest == gap && cents % 2 == 1 ? cents + 1 : cents)
        return whole < 0 ? -rounded : rounded
    }

    mutating func add(_ quantity: Money, for value: Money, in currency: String) {
        let count = Self.number(quantity, Self.small), cost = Self.number(value, Int128(Money.parts(of: currency)))
        if count > 0, value.num != 0 {
            if let known = self.currency, known != currency { isMixed = true }
            self.currency = currency
            lots.append(Lot(count: count, cost: cost))
        } else if value.num == 0 {
            // A split: as many for the same money.
            let before = lots.reduce(0) { $0 + $1.count }
            guard before > 0, before + count > 0 else { return }
            var left = before + count
            for index in lots.indices {
                let new = index == lots.count - 1 ? left : lots[index].count * (before + count) / before
                lots[index].count = new
                left -= new
            }
        } else if count < 0 {
            _ = take(-count)
        }
    }

    private mutating func take(_ count: Int128) -> Int128 {
        var left = count, cost: Int128 = 0
        while left > 0, let first = lots.first {
            let part = min(left, first.count), worth = part == first.count ? first.cost : Self.share(first.cost, part, of: first.count)
            cost += worth
            left -= part
            if part == first.count { lots.removeFirst() } else { lots[0] = Lot(count: first.count - part, cost: first.cost - worth) }
        }
        return cost
    }

    /// What the oldest ones had cost. Nil when there are not so many, or they were bought in another currency.
    public func cost(of quantity: Money, in currency: String) -> Money? {
        let wanted = Self.number(quantity, Self.small)
        guard !isMixed, self.currency == currency, wanted > 0, wanted <= lots.reduce(0, { $0 + $1.count }) else { return nil }
        var copy = self
        return Int64(exactly: copy.take(wanted)).flatMap { try? Money(num: $0, denom: Money.parts(of: currency)).normalized() }
    }
}

extension BookStore {
    public func security(of account: Guid) throws -> Security? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.security(of: account)
    }

    /// Everything up to the end of a day.
    public func holding(in account: Guid, through day: String) throws -> Holding {
        guard let document else { throw BookStoreError.cannotOpen }
        let own = document.currency()?.code ?? ""
        var holding = Holding()
        let all = try transactions().filter { !$0.voided && $0.date.prefix(10) <= day && $0.splits.contains { $0.accountGuid == account } }
        for transaction in all.reversed().sorted(by: { $0.date.prefix(10) < $1.date.prefix(10) }) {
            for split in transaction.splits where split.accountGuid == account {
                let quantity = split.quantity ?? split.value
                if quantity.num != 0 { holding.add(quantity, for: split.value, in: document.currency(of: transaction.guid) ?? own) }
            }
        }
        return holding
    }

    /// Written down the way that the manual of GnuCash describes, with one save.
    public func record(_ trade: Trade, ids: any IDGenerator) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard Self.isDate(trade.date) else { throw JournalError.invalidDate }
        guard document.transaction(trade.id) == nil else { throw JournalError.alreadyPosted(trade.id) }
        let known = Set(document.accounts().map(\.guid)), used = [trade.shares, trade.money, trade.fee?.account, trade.income?.account].compactMap(\.self)
        for id in used where !known.contains(id) { throw JournalError.unknownAccount(id) }
        guard let security = document.security(of: trade.shares) else { throw JournalError.unknownAccount(trade.shares) }
        let own = document.currency()?.code ?? "", currency = trade.money.flatMap { document.foreignAccounts()[$0]?.code } ?? own

        typealias Side = (accountGuid: Guid, value: Money, splitGuid: Guid)
        var sides: [Side] = [], quantities: [Guid: Money] = [:]
        func add(_ account: Guid, _ value: Money, _ quantity: Money? = nil) {
            let id = ids.guid()
            sides.append((account, value, id))
            if let quantity { quantities[id] = quantity }
        }
        let fee = trade.fee?.amount ?? .zero, income = trade.income?.amount ?? .zero
        switch trade.kind {
        case .buy:
            add(trade.shares, trade.amount, trade.quantity)
            if let part = trade.fee { add(part.account, part.amount) }
            if let money = trade.money { add(money, try Money.add(trade.amount, fee).negated()) }
        case .sell:
            add(trade.shares, trade.amount.negated(), trade.quantity.negated())
            if let part = trade.fee { add(part.account, part.amount) }
            if let money = trade.money { add(money, try Money.add(trade.amount, fee.negated())) }
            if let part = trade.income, income.num != 0 {
                // No shares move here: it takes the profit out of what they are said to have cost.
                add(trade.shares, income, .zero)
                add(part.account, income.negated())
            }
        case .dividend:
            add(trade.shares, .zero, .zero)
            if let part = trade.income { add(part.account, part.amount.negated()) }
            if let money = trade.money { add(money, trade.amount) }
        case .split:
            add(trade.shares, .zero, trade.quantity)
        }
        guard try sides.reduce(Money.zero, { try Money.add($0, $1.value) }) == .zero else { throw JournalError.unbalanced }
        document.postTransaction(guid: trade.id, date: trade.date, description: trade.description, splits: sides, currency: currency, quantities: quantities)
        document.setAction(trade.kind.rawValue, of: trade.id)
        if let price = trade.price, price.num > 0 {
            note(
                [PriceDraft(commodity: security.ref, currency: .init(space: "CURRENCY", id: currency), date: trade.date, type: "transaction", value: price)], ids,
                in: document, from: "user:stock-transaction")
        }
        try save()
    }
}
