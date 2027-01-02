// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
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
    /// The word of GnuCash's assistant for the side of the shares.
    static let stock = "Stock"

    public enum Kind: String, Sendable {
        case buy = "Buy", sell = "Sell", dividend = "Dividend", split = "Split"
        /// Money that comes back and was a part of what the shares cost.
        case capital
        /// Counted as paid out, but it stayed in the fund. The shares have cost so much more.
        case distribution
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
    /// There are fewer than none: what was sold was borrowed. Dividends are then paid, not received.
    public let isShort: Bool
    /// What they cost or brought, with a fee that belongs to that.
    public let amount: Money
    public let money: Guid?
    /// Nil when the fee is a part of the cost, or takes from the proceeds.
    public let fee: Part?
    /// The profit and where it is counted, or the dividend. A loss is negative.
    public let income: Part?
    public let price: Money?
    /// The moment it is written down, which says what came first on one day.
    public let entered: Date?

    public init(
        id: Guid, kind: Kind, date: String, description: String, shares: Guid, quantity: Money, amount: Money, money: Guid?, fee: Part? = nil, income: Part? = nil,
        price: Money? = nil, isShort: Bool = false, entered: Date? = nil
    ) {
        (self.isShort, self.entered) = (isShort, entered)
        (self.id, self.kind, self.date, self.description, self.shares) = (id, kind, date, description, shares)
        (self.quantity, self.amount, self.money, self.fee, self.income, self.price) = (quantity, amount, money, fee, income, price)
    }
}

/// What is left of what was bought, the oldest first. Shares that were sold without having them count below zero, with what they brought.
public struct Holding: Sendable {
    private static let small: Int128 = 1_000_000
    /// Both are negative for shares that are owed.
    private struct Lot {
        var count: Int128, cost: Int128
    }

    private var lots: [Lot] = []
    /// Nil when something was bought in more than one currency.
    public private(set) var currency: String?
    private var isMixed = false

    private static func number(_ amount: Money, _ scale: Int128) -> Int128 { Int128(amount.num) * scale / Int128(amount.denom) }

    private var whole: Int128 { lots.reduce(0) { $0 + $1.count } }
    public var count: Money { (try? Money(num: Int64(clamping: whole), denom: Int64(Self.small)).normalized()) ?? .zero }

    /// Half a cent goes to the even one.
    private static func share(_ whole: Int128, _ part: Int128, of count: Int128) -> Int128 {
        guard count != 0 else { return 0 }
        let product = whole.magnitude * part.magnitude, all = count.magnitude, cents = product / all, rest = product % all, gap = all - rest
        let rounded = Int128(rest > gap || rest == gap && cents % 2 == 1 ? cents + 1 : cents)
        return whole < 0 ? -rounded : rounded
    }

    private mutating func see(_ currency: String) {
        if let known = self.currency, known != currency { isMixed = true }
        self.currency = currency
    }

    mutating func add(_ quantity: Money, for value: Money, in currency: String) {
        let count = Self.number(quantity, Self.small), cost = Self.number(value, Int128(Money.parts(of: currency))), before = whole
        if value.num == 0 {
            // A split: as many for the same money.
            guard before != 0, (before + count).signum() == before.signum() else { return }
            var left = before + count
            for index in lots.indices {
                let new = index == lots.count - 1 ? left : lots[index].count * (before + count) / before
                lots[index].count = new
                left -= new
            }
        } else if before.signum() * count.signum() >= 0 {
            see(currency)
            lots.append(Lot(count: count, cost: cost))
        } else {
            let part = min(before.magnitude, count.magnitude)
            _ = take(Int128(part))
            // More than there were: the rest begins on the other side of zero.
            guard count.magnitude > part else { return }
            let rest = count.magnitude - part
            see(currency)
            lots.append(Lot(count: count < 0 ? -Int128(rest) : Int128(rest), cost: Self.share(cost, Int128(rest), of: count)))
        }
    }

    /// Money that belongs to what they cost, or is taken from it, the same for each share.
    mutating func change(_ value: Money, in currency: String) {
        let cost = Self.number(value, Int128(Money.parts(of: currency))), all = whole
        guard all != 0, cost != 0 else { return }
        see(currency)
        var left = cost
        for index in lots.indices {
            let part = index == lots.count - 1 ? left : Self.share(cost, lots[index].count, of: all)
            lots[index].cost += part
            left -= part
        }
    }

    /// The cost of so many, and less than nothing for shares that are owed.
    private mutating func take(_ count: Int128) -> Int128 {
        var left = count, cost: Int128 = 0
        while left > 0, let first = lots.first {
            let there = Int128(first.count.magnitude), part = min(left, there), worth = part == there ? first.cost : Self.share(first.cost, part, of: there)
            cost += worth
            left -= part
            if part == there { lots.removeFirst() } else { lots[0] = Lot(count: first.count < 0 ? first.count + part : first.count - part, cost: first.cost - worth) }
        }
        return cost
    }

    /// What the oldest ones had cost, or brought when they are owed. Nil when there are not so many, or they were bought in another currency.
    public func cost(of quantity: Money, in currency: String) -> Money? {
        let wanted = Self.number(quantity, Self.small)
        guard !isMixed, self.currency == currency, wanted > 0, wanted.magnitude <= whole.magnitude else { return nil }
        var copy = self
        let isShort = whole < 0, cost = copy.take(wanted)
        return Int64(exactly: isShort ? -cost : cost).flatMap { try? Money(num: $0, denom: Money.parts(of: currency)).normalized() }
    }
}

extension BookStore {
    /// One of so many parts is the smallest that the account counts.
    public func shareParts(of account: Guid) throws -> Int64 {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.shareParts(of: account)
    }

    public func security(of account: Guid) throws -> Security? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.security(of: account)
    }

    /// Everything up to the end of a day.
    public func holding(in account: Guid, through day: String) throws -> Holding {
        guard let document else { throw BookStoreError.cannotOpen }
        let own = document.currency()?.code ?? ""
        var holding = Holding()
        let kinds = Dictionary(uniqueKeysWithValues: document.accounts().map { ($0.guid, $0.type) })
        /// Money without shares is a profit when an income account has the other side of it, which says nothing about the shares that are
        /// left. Else it is a fee or money that comes back. What a fund only counts as paid out looks like a profit, but for the word "Stock",
        /// which the stock assistant of GnuCash gives to that side.
        func belongs(_ side: StoredSplit, _ transaction: StoredTransaction) -> Bool {
            if let id = side.guid, document.action(of: id, in: transaction.guid) == Trade.stock { return true }
            return !transaction.splits.contains {
                $0.accountGuid != account && ["INCOME", "EXPENSE", "EQUITY"].contains(kinds[$0.accountGuid]) && $0.value == side.value.negated()
            }
        }
        let all = try transactions().filter { !$0.voided && $0.date.prefix(10) <= day && $0.splits.contains { $0.accountGuid == account } }
        let order = document.entryOrder(of: Set(all.map(\.guid)))
        for transaction in all.sorted(by: { ($0.date.prefix(10), order[$0.guid] ?? 0) < ($1.date.prefix(10), order[$1.guid] ?? 0) }) {
            let currency = document.currency(of: transaction.guid) ?? own, sides = transaction.splits.filter { $0.accountGuid == account }
            func count(_ side: StoredSplit) -> Money { side.quantity ?? side.value }
            var rest = try sides.filter { count($0).num == 0 && $0.value.num != 0 && belongs($0, transaction) }.reduce(Money.zero) { try Money.add($0, $1.value) }
            for side in sides where count(side).num != 0 {
                // A fee is a part of what these ones have cost.
                holding.add(count(side), for: side.value.num == 0 ? .zero : try Money.add(side.value, rest), in: currency)
                if side.value.num != 0 { rest = .zero }
            }
            if rest.num != 0 { holding.change(rest, in: currency) }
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
        let own = document.currency()?.code ?? "", currency = (trade.money ?? trade.income?.account).flatMap { document.foreignAccounts()[$0]?.code } ?? own

        typealias Side = (accountGuid: Guid, value: Money, splitGuid: Guid)
        var sides: [Side] = [], quantities: [Guid: Money] = [:]
        func add(_ account: Guid, _ value: Money, _ quantity: Money? = nil) {
            let id = ids.guid()
            sides.append((account, value, id))
            if let quantity { quantities[id] = quantity }
        }
        let fee = trade.fee?.amount ?? .zero, income = trade.income?.amount ?? .zero
        /// Who owes shares pays what others receive.
        func turned(_ amount: Money) -> Money { trade.isShort ? amount.negated() : amount }
        /// No shares move here: it takes the profit out of what they are said to have cost.
        func gain() throws {
            guard let part = trade.income, income.num != 0 else { return }
            add(trade.shares, income, .zero)
            add(part.account, income.negated())
        }
        switch trade.kind {
        case .buy:
            add(trade.shares, trade.amount, trade.quantity)
            if let part = trade.fee { add(part.account, part.amount) }
            if let money = trade.money { add(money, try Money.add(trade.amount, fee).negated()) }
            try gain()
        case .sell:
            add(trade.shares, trade.amount.negated(), trade.quantity.negated())
            if let part = trade.fee { add(part.account, part.amount) }
            if let money = trade.money { add(money, try Money.add(trade.amount, fee.negated())) }
            try gain()
        case .dividend:
            add(trade.shares, .zero, .zero)
            if let part = trade.income { add(part.account, turned(part.amount).negated()) }
            if let money = trade.money { add(money, turned(trade.amount)) }
        case .capital:
            add(trade.shares, turned(trade.amount).negated(), .zero)
            if let money = trade.money { add(money, turned(trade.amount)) }
        case .distribution:
            add(trade.shares, turned(income), .zero)
            if let part = trade.income { add(part.account, turned(income).negated()) }
        case .split:
            add(trade.shares, .zero, trade.quantity)
        }
        guard try sides.reduce(Money.zero, { try Money.add($0, $1.value) }) == .zero else { throw JournalError.unbalanced }
        document.postTransaction(guid: trade.id, date: trade.date, description: trade.description, splits: sides, currency: currency, quantities: quantities)
        switch trade.kind {
        case .buy, .sell, .dividend, .split: document.setAction(trade.kind.rawValue, of: trade.id)
        case .capital, .distribution:
            document.setAction(trade.kind == .capital ? "Cash" : "Dividend", of: trade.id)
            document.setAction(Trade.stock, of: trade.id, in: trade.shares)
        }
        if let entered = trade.entered { document.setEntered(entered, of: trade.id) }
        if let price = trade.price, price.num > 0 {
            note(
                [PriceDraft(commodity: security.ref, currency: .init(space: "CURRENCY", id: currency), date: trade.date, type: "transaction", value: price)], ids,
                in: document, from: "user:stock-transaction")
        }
        try save()
    }
}
