// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Shares bought and sold.
extension LocalBook {
    private func security(of account: Guid, in store: BookStore) async throws -> Security {
        guard let found = try await store.security(of: account) else { throw Self.invalid(say("This account is not kept in shares.")) }
        return found
    }

    /// "12.5", to a millionth of a share.
    private static func count(_ text: String) -> Money? {
        guard let value = try? Money.parseExact(text), value.num > 0, let rounded = try? value.rounded(toFraction: 1_000_000), rounded.normalized() == value.normalized() else { return nil }
        return value.normalized()
    }

    static func countText(_ count: Money) -> String {
        guard var text = try? count.formatted(fraction: 1_000_000) else { return "0" }
        while text.contains("."), text.last == "0" || text.last == "." { text.removeLast() }
        return text
    }

    func holding(_ call: GetHolding) async throws -> GetHolding.Reply {
        let store = try opened().store, security = try await security(of: call.accountId, in: store)
        let holding = try await store.holding(in: call.accountId, through: call.day.rawValue)
        let cost = call.count.flatMap(Self.count).flatMap { holding.cost(of: $0, in: call.currency) }
        let accounts = Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account) })
        let shares = Set(accounts.values.filter { ["STOCK", "MUTUAL"].contains($0.accountType) }.map(\.guid))
        var money: Guid?, income: Guid?
        // The newest first. The same shares were paid from there last time, or else others were.
        for isSame in [true, false] {
            for transaction in try await store.transactions() where money == nil || income == nil {
                guard !transaction.voided, transaction.splits.contains(where: { isSame ? $0.accountGuid == call.accountId : shares.contains($0.accountGuid) }) else { continue }
                for split in transaction.splits {
                    switch accounts[split.accountGuid]?.accountType {
                    case "BANK", "CASH", "ASSET", "CREDIT", "LIABILITY": money = money ?? split.accountGuid
                    case "INCOME": income = income ?? split.accountGuid
                    default: break
                    }
                }
            }
        }
        return .init(
            security: .init(market: security.market, code: security.code, name: security.name), held: Self.countText(holding.count),
            cost: try cost.map(Self.cents), money: money, income: income)
    }

    func portfolio(_ call: RunPortfolio) async throws -> RunPortfolio.Reply {
        let store = try opened().store, choices = call.choices
        var options = PortfolioOptions()
        (options.accounts, options.prefersList, options.showsEmpty) = (choices.accounts, choices.prefersList, choices.showsEmpty)
        options.basis = switch choices.basis {
        case .average: .average
        case .firstIn: .firstIn
        case .lastIn: .lastIn
        }
        options.fees = switch choices.fees {
        case .inBasis: .inBasis
        case .inGain: .inGain
        case .leftOut: .leftOut
        }
        options.prices = switch choices.prices {
        case .before: .before
        case .latest: .latest
        default: .nearest
        }
        func sums(_ sums: Portfolio.Sums) throws -> RunPortfolio.Sums {
            .init(
                basis: try Self.cents(sums.basis), value: try Self.cents(sums.value), moneyIn: try Self.cents(sums.moneyIn), moneyOut: try Self.cents(sums.moneyOut),
                realized: try Self.cents(sums.realized), unrealized: try Self.cents(sums.unrealized), gain: try Self.cents(sums.gain), income: try Self.cents(sums.income),
                fees: try Self.cents(sums.fees), back: try Self.cents(sums.back), rateOfGain: sums.rateOfGain, rateOfReturn: sums.rateOfReturn)
        }
        let found = try await store.portfolio(on: call.day.rawValue, options)
        var rows: [RunPortfolio.Row] = []
        for row in found.rows {
            let security = try await store.security(of: row.account)
            rows.append(.init(
                account: row.account, name: row.name, code: security?.code ?? "", shares: Self.countText(row.shares), price: row.price.map(Self.priceText),
                currency: row.currency, sums: try sums(row.sums)))
        }
        return .init(currency: try await currency(of: store), rows: rows, total: try sums(found.total), complete: found.isComplete)
    }

    func shareLots(_ call: RunShareLots) async throws -> RunShareLots.Reply {
        let store = try opened().store, choices = call.choices
        let prices: PriceSource = switch choices.prices {
        case .nearest: .nearest
        case .latest: .latest
        default: .before
        }
        func sums(_ sums: ShareLots.Sums) throws -> RunShareLots.Sums {
            var told = RunShareLots.Sums(
                bought: try Self.cents(sums.bought), soldCost: try Self.cents(sums.soldCost), sold: try Self.cents(sums.sold), short: try Self.cents(sums.short), long: try Self.cents(sums.long),
                cost: try Self.cents(sums.cost), value: try Self.cents(sums.value), openShort: try Self.cents(sums.openShort), openLong: try Self.cents(sums.openLong))
            (told.soldCostLong, told.soldLong, told.returned, told.openReturned) = (try Self.cents(sums.soldCostLong), try Self.cents(sums.soldLong), sums.returned, sums.openReturned)
            (told.soldCostShort, told.soldShort) = (try Self.cents(Money.subtract(sums.soldCost, sums.soldCostLong)), try Self.cents(Money.subtract(sums.sold, sums.soldLong)))
            (told.gain, told.openGain) = (try Self.cents(Money.add(sums.short, sums.long)), try Self.cents(Money.add(sums.openShort, sums.openLong)))
            return told
        }
        func entry(_ entry: ShareLots.Entry) throws -> RunShareLots.Entry? {
            guard let day = Day(entry.day) else { return nil }
            return .init(
                day: day, shares: Self.countText(entry.shares), left: Self.countText(entry.left), value: try Self.cents(entry.value), cost: try entry.cost.map(Self.cents),
                gain: try entry.cost.map { try Self.cents(Money.subtract(entry.value, $0)) }, isLong: entry.isLong)
        }
        var options = ShareLots.Options()
        (options.accounts, options.showsClosed, options.prices, options.years) = (choices.accounts, choices.showsClosed, prices, min(max(choices.years, 0), 50))
        (options.showsUnsorted, options.showsEmpty, options.warnings) = (choices.showsUnsorted, choices.showsEmpty, choices.showsOnlyDoubtful ? Set(choices.warnings.compactMap { ShareLots.Warning(rawValue: $0.rawValue) }) : nil)
        let found = try await store.shareLots(from: call.from.rawValue, to: call.to.rawValue, options)
        var rows: [RunShareLots.Row] = []
        for row in found.rows {
            let lots = try row.lots.compactMap { lot -> RunShareLots.Lot? in
                guard let opened = Day(lot.opened) else { return nil }
                var told = RunShareLots.Lot(
                    title: lot.title, opened: opened, closed: lot.closed.flatMap { Day($0) }, shares: Self.countText(lot.shares), sums: try sums(lot.sums), rate: lot.rate, openRate: lot.openRate,
                    isMixed: lot.isMixed)
                (told.entries, told.dropsBelowZero, told.written) = (try lot.entries.compactMap(entry), lot.dropsBelowZero, try lot.written.map(Self.cents))
                return told
            }
            var told = RunShareLots.Row(account: row.account, name: row.name, code: try await store.security(of: row.account)?.code ?? "", lots: lots, sums: try sums(row.sums))
            (told.rate, told.openRate, told.loose, told.held) = (row.rate, row.openRate, try row.looseEntries.compactMap(entry), row.held.map(Self.countText))
            rows.append(told)
        }
        return .init(currency: try await currency(of: store), rows: rows, total: try sums(found.total), complete: found.isComplete, loose: found.loose)
    }

    func makeLots(_ call: MakeShareLots) async throws -> MakeShareLots.Reply {
        let store = try opened().store, ids = ids, name = say("Lot")
        return .init(made: try await saving { try await store.makeLots(of: call.accounts, named: name, ids: ids) })
    }

    func averageCost(_ call: RunAverageCost) async throws -> RunAverageCost.Reply {
        let store = try opened().store, currency = try await currency(of: store)
        func first(_ accounts: [Account]) -> Account? {
            for account in accounts {
                if call.account.map({ $0 == account.guid }) ?? ["STOCK", "MUTUAL"].contains(account.accountType) { return account }
                if let found = first(account.children) { return found }
            }
            return nil
        }
        func sums(_ steps: [AverageCost.Step]) throws -> RunAverageCost.Sums {
            func sum(_ path: KeyPath<AverageCost.Step, Money>) throws -> Amount { try Self.cents(steps.reduce(Money.zero) { try Money.add($0, $1[keyPath: path]) }) }
            return .init(
                paid: try sum(\.paid), dividend: try sum(\.dividend), sold: try sum(\.sold), fees: try sum(\.fees), soldCost: try sum(\.soldCost), gross: try sum(\.gross), net: try sum(\.net),
                written: try sum(\.written))
        }
        guard let account = first(try await store.accounts()) else {
            guard call.account == nil else { throw Self.invalid(say("That account is no longer in your book.")) }
            return .init(account: nil, name: "", code: "", currency: currency, steps: [], total: try sums([]), complete: true)
        }
        let found = try await store.averageCost(of: account.guid, from: call.from.rawValue, to: call.to.rawValue, capitalizes: call.capitalizes, feeWord: call.feeWord)
        let steps = try found.steps.compactMap { step -> RunAverageCost.Step? in
            guard let day = Day(step.day), let kind = RunAverageCost.Kind(rawValue: step.kind.rawValue) else { return nil }
            return .init(
                id: step.transaction, day: day, words: step.words, kind: kind, moved: Self.countText(step.moved), left: Self.countText(step.left), sums: try sums([step]),
                cost: try Self.cents(step.cost), each: try Self.cents(step.each), soFar: try Self.cents(step.netSoFar), withDividends: try Self.cents(step.withDividends))
        }
        return .init(
            account: account.guid, name: account.name, code: try await store.security(of: account.guid)?.code ?? "", currency: currency, steps: steps, total: try sums(found.steps),
            complete: found.isComplete)
    }

    /// With at least two places, and with more where it has them.
    private static func priceText(_ price: Money) -> String {
        guard var text = try? price.formatted(fraction: 10_000) else { return "0" }
        while text.hasSuffix("0"), text.split(separator: ".").last.map({ $0.count > 2 }) == true { text.removeLast() }
        return text
    }

    func recordTrade(_ call: RecordTrade) async throws -> RecordTrade.Reply {
        let store = try opened().store
        _ = try await security(of: call.accountId, in: store)
        if try await store.transactions().contains(where: { $0.guid == call.id }) { return .init(transactionId: call.id) }
        guard try await store.account(call.accountId)?.placeholder == false else { throw Self.invalid(say("This account only groups other accounts.")) }
        let holding = try await store.holding(in: call.accountId, through: call.day.rawValue)

        // Everything that is money has to be in the currency of the account that pays.
        let others = [call.moneyId, call.feeAccountId, call.incomeId].compactMap(\.self)
        let units = try await check(others, in: store, anyCurrency: true), own = try await currency(of: store)
        let currency = (call.moneyId ?? call.incomeId).flatMap { units[$0] } ?? own
        guard others.allSatisfy({ units[$0] == currency }) else { throw Self.invalid(say("All accounts of a trade have to be in \(currency).")) }
        func money(_ amount: Amount?) throws -> Money { try amount.map { try Money.parseHalfUp($0.rawValue, fraction: Money.coins(of: currency)) } ?? .zero }

        var amount = try money(call.amount), quantity = Money.zero, fee: Trade.Part?, income: Trade.Part?, price: Money?
        let isShort = holding.count.num < 0
        if ![.dividend, .capital, .distribution].contains(call.kind) {
            guard let count = Self.count(call.count) else { throw Self.invalid(say("Enter how many shares.")) }
            quantity = count
        }
        if call.kind != .split {
            guard amount.num > 0, call.moneyId != nil || call.kind == .distribution else { throw Self.invalid(say("Enter the amount and where the money went.")) }
        }
        switch call.kind {
        case .buy, .sell:
            price = try Self.price(of: quantity, for: amount)
            let paid = try money(call.fee)
            guard paid.num >= 0 else { throw Self.invalid(say("A fee cannot be negative.")) }
            if let account = call.feeAccountId, paid.num > 0 { fee = .init(account: account, amount: paid) } else {
                amount = try Money.add(amount, call.kind == .buy ? paid : paid.negated())
            }
            // Buying back what was sold without having it ends in a profit, too.
            if call.kind == .sell ? holding.count.num > 0 : isShort {
                let there = isShort ? holding.count.negated() : holding.count
                guard try Money.add(there, quantity.negated()).num >= 0 else {
                    let text = AmountText.typed(Self.countText(there))
                    throw Self.invalid(isShort ? say("Only \(text) shares were owed on that day. Enter the rest as a purchase of its own.") : say("There were only \(text) shares on that day."))
                }
                let profit = try money(call.profit)
                if profit.num != 0 {
                    guard let account = call.incomeId else { throw Self.invalid(say("Choose where the profit is counted.")) }
                    income = .init(account: account, amount: profit)
                }
            }
        case .dividend:
            guard let account = call.incomeId else { throw Self.invalid(say("Choose where the dividend is counted.")) }
            income = .init(account: account, amount: amount)
        case .capital, .distribution:
            guard holding.count.num != 0 else { throw Self.invalid(say("There were no shares on that day.")) }
            if call.kind == .distribution {
                guard let account = call.incomeId else { throw Self.invalid(say("Choose where the distribution is counted.")) }
                income = .init(account: account, amount: amount)
            }
        case .split:
            guard holding.count.num != 0 else { throw Self.invalid(say("There were no shares on that day.")) }
            quantity = try Money.add(isShort ? quantity.negated() : quantity, holding.count.negated())
            guard quantity.num != 0 else { throw Self.invalid(say("There are as many shares as before.")) }
        }
        let kind: Trade.Kind = switch call.kind {
        case .buy: .buy
        case .sell: .sell
        case .dividend: .dividend
        case .split: .split
        case .capital: .capital
        case .distribution: .distribution
        }
        let words = String(call.description.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !words.isEmpty else { throw Self.invalid(say("Add a description.")) }
        let trade = Trade(
            id: call.id, kind: kind, date: call.day.rawValue, description: words, shares: call.accountId, quantity: quantity, amount: amount,
            money: [.split, .distribution].contains(kind) ? nil : call.moneyId, fee: fee, income: income, price: price, isShort: isShort, entered: clock.now())
        let ids = ids
        try await saving { try await store.record(trade, ids: ids) }
        return .init(transactionId: call.id)
    }

    private static func price(of quantity: Money, for amount: Money) throws -> Money? {
        let (top, isTooHigh) = amount.num.multipliedReportingOverflow(by: quantity.denom), (bottom, isTooLow) = quantity.num.multipliedReportingOverflow(by: amount.denom)
        return isTooHigh || isTooLow || bottom <= 0 ? nil : try Money(num: top, denom: bottom).normalized()
    }
}
