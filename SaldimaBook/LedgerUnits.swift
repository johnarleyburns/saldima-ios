// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// What turns the amounts of a list of transactions into one currency. Every rule here was found by asking GnuCash 5.16, and is
/// held by Fixtures/answers/currency-ledger.json.
final class LedgerUnits {
    private let units: ForeignUnits?
    private let transactions: [StoredTransaction]
    private let source: PriceSource
    /// What everything is written in.
    private let target: CommodityRef?
    private var known: [String: [CommodityRef: Rate]] = [:]
    private var missing: Set<String> = []

    /// Nothing is turned: each account is in its own unit.
    private let keepsUnits: Bool

    init(_ units: ForeignUnits?, _ transactions: [StoredTransaction], _ source: PriceSource, only: CommodityRef?, keepsUnits: Bool = false) {
        self.keepsUnits = keepsUnits
        (self.units, self.transactions, self.source, target) = (units, transactions, source, only ?? units?.base)
    }

    private var coins: Int64 { target.map { $0.space == "CURRENCY" ? Money.coins(of: $0.id) : 100 } ?? 100 }

    private func unit(of account: Guid) -> CommodityRef? { units.map { $0.units[account] ?? $0.base } }

    /// Nil for the book's own currency.
    func foreign(_ account: Guid) -> CommodityRef? { units?.units[account] }

    /// In the account's own unit.
    func own(_ split: StoredSplit) -> Money {
        guard let units, units.units[split.accountGuid] != nil else { return split.value }
        return split.guid.flatMap { units.amounts[$0] } ?? .zero
    }

    /// Nil when that is what the list is in.
    func held(_ split: StoredSplit, isTurned: Bool) -> LedgerLine.Held? {
        guard !keepsUnits, let units, let unit = units.units[split.accountGuid], unit != target else { return nil }
        let amount = own(split)
        return amount.num == 0 ? nil : .init(amount: isTurned ? amount.negated() : amount, unit: unit.id, isCurrency: unit.space == "CURRENCY")
    }

    /// What was voided says what it was, where that is known in the currency of the list.
    func voided(_ split: StoredSplit) -> Money {
        unit(of: split.accountGuid) == units?.base && target == units?.base ? split.voidFormerValue ?? split.value : .zero
    }

    /// How many shares or how much of another currency, and what one of them was entered for. Nil in the currency of the entry.
    func trade(_ split: StoredSplit, in transaction: StoredTransaction) throws -> (count: Money, price: Money?, currency: String)? {
        guard let units, let unit = units.units[split.accountGuid] else { return nil }
        let currency = units.currencies[transaction.guid] ?? units.base, count = own(split)
        guard unit != currency, count.num != 0 else { return nil }
        let value = Rate(Int128(split.value.num.magnitude), Int128(split.value.denom)), one = Rate(Int128(count.num.magnitude), Int128(count.denom))?.inverse
        return (count, try one.flatMap { value?.times($0) }?.of(Money(num: 1, denom: 1), coins: 1_000_000), currency.id)
    }

    /// At the price of the day. What has no price is worth nothing.
    func worth(_ amount: Money, in account: Guid, on day: String) throws -> Money {
        guard !keepsUnits, let unit = unit(of: account), let target, unit != target, amount.num != 0 else { return amount }
        return try rate(unit, target, day)?.of(amount, coins: coins) ?? .zero
    }

    /// The same for something that is kept in this unit. Nil is the book's own currency.
    func worth(_ amount: Money, of unit: CommodityRef?, on day: String) throws -> Money {
        guard let unit = unit ?? units?.base, let target, unit != target, amount.num != 0 else { return amount }
        return try rate(unit, target, day)?.of(amount, coins: coins) ?? .zero
    }

    /// What a side counted for in its entry, and not what it is worth: dollars paid for euros are those dollars.
    func value(of split: StoredSplit, in transaction: StoredTransaction, on day: String) throws -> Money {
        guard let units, let target, let currency = units.currencies[transaction.guid], split.guid.map({ units.turned[$0] == nil }) ?? true, currency != target else { return split.value }
        return try rate(currency, target, day)?.of(split.value, coins: coins) ?? .zero
    }

    private func rate(_ unit: CommodityRef, _ target: CommodityRef, _ day: String) throws -> Rate? {
        guard let units else { return nil }
        if source == .averageCost || source == .weighted {
            let rates: [CommodityRef: Rate]
            if let found = known[day] { rates = found } else {
                rates = try units.rates(on: day, source, of: transactions)
                known[day] = rates
            }
            let one = unit == units.base ? Rate(1, 1) : rates[unit]
            return target == units.base ? one : rates[target]?.inverse.flatMap { one?.times($0) }
        }
        if let found = known[day]?[unit] { return found }
        let key = "\(day) \(unit.space):\(unit.id)"
        guard !missing.contains(key) else { return nil }
        guard let found = units.exchange.rate(unit, in: target, on: day, source) else {
            missing.insert(key)
            return nil
        }
        known[day, default: [:]][unit] = found
        return found
    }
}

extension ReportBook {
    /// When everything that is listed is kept in the same other currency or share, that is what the list is in.
    public func onlyUnit(of accounts: Set<Guid>) -> (code: String, isCurrency: Bool)? { onlyRef(of: accounts).map { ($0.id, $0.space == "CURRENCY") } }

    func onlyRef(of accounts: Set<Guid>) -> CommodityRef? {
        guard let units, let first = accounts.first.flatMap({ units.units[$0] }), accounts.allSatisfy({ units.units[$0] == first }) else { return nil }
        return first
    }
}
