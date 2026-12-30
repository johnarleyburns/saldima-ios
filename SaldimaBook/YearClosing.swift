// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Moves what was earned and spent into equity, so that a new year starts at zero. It does what "Close Book" does in GnuCash: one
/// entry for the income and one for the expenses in each currency, marked as closing. Nothing is locked, and deleting them undoes it.
public struct YearClosing: Equatable, Sendable {
    /// All income accounts of one currency, or all expense accounts.
    public struct Part: Equatable, Sendable {
        public let isIncome: Bool
        public let currency: String
        /// What each account has, with the sign that the book gives it.
        public let accounts: [(guid: Guid, balance: Money)]
        public let total: Money

        public static func == (one: Part, other: Part) -> Bool {
            one.isIncome == other.isIncome && one.currency == other.currency && one.total == other.total
                && one.accounts.map(\.guid) == other.accounts.map(\.guid) && one.accounts.map(\.balance) == other.accounts.map(\.balance)
        }
    }

    /// A day on which it was done.
    public struct Past: Equatable, Sendable {
        public let day: String
        public let words: String
        public let entries: [Guid]
        /// Where it went, without the accounts of other currencies below them.
        public let income: Guid?
        public let expenses: Guid?
    }

    public let parts: [Part]
    /// The latest first.
    public let past: [Past]
}

public enum YearClosingError: Error, Equatable {
    case notEquity, nothingToClose
}

extension BookStore {
    /// What closing on a day would move, and what was closed before.
    public func yearClosing(on day: String) throws -> YearClosing {
        guard let document else { throw BookStoreError.cannotOpen }
        guard Self.isDate(day) else { throw JournalError.invalidDate }
        let own = document.currency()?.code ?? "", foreign = document.foreignAccounts(), all = document.accounts()
        let kinds = Dictionary(uniqueKeysWithValues: all.map { ($0.guid, $0) })
        func unit(_ account: Guid) -> String { foreign[account]?.code ?? own }
        var balances: [Guid: Money] = [:], marked: [String: [StoredTransaction]] = [:]
        let closings = document.closingTransactions()
        for transaction in try transactions() where !transaction.voided {
            let date = String(transaction.date.prefix(10))
            if closings.contains(transaction.guid) { marked[date, default: []].append(transaction) }
            guard date <= day else { continue }
            for split in transaction.splits where ["INCOME", "EXPENSE"].contains(kinds[split.accountGuid]?.type) {
                balances[split.accountGuid] = try Money.add(balances[split.accountGuid] ?? .zero, split.quantity ?? split.value)
            }
        }
        var parts: [YearClosing.Part] = []
        for kind in ["INCOME", "EXPENSE"] {
            let found = all.filter { $0.type == kind && foreign[$0.guid]?.isCurrency != false }.compactMap { one in balances[one.guid].flatMap { $0.num == 0 ? nil : (guid: one.guid, balance: $0) } }
            // The book's own currency first.
            for currency in Set(found.map { unit($0.guid) }).sorted(by: { ($0 == own ? 0 : 1, $0) < ($1 == own ? 0 : 1, $1) }) {
                let accounts = found.filter { unit($0.guid) == currency }
                // In whole cents, as GnuCash writes them.
                let coins = Money.coins(of: currency)
                func written(_ money: Money) throws -> Money {
                    guard money.denom > 0, coins.isMultiple(of: money.denom) else { return money }
                    let (num, isTooLarge) = money.num.multipliedReportingOverflow(by: coins / money.denom)
                    guard !isTooLarge else { throw MoneyError.overflow }
                    return try Money(num: num, denom: coins)
                }
                parts.append(
                    .init(
                        isIncome: kind == "INCOME", currency: currency, accounts: try accounts.map { ($0.guid, try written($0.balance)) },
                        total: try written(try accounts.reduce(.zero) { try Money.add($0, $1.balance) })))
            }
        }
        let past = marked.sorted { $0.key > $1.key }.map { date, entries in
            func place(_ kind: String) -> Guid? {
                let one = entries.first { $0.splits.contains { kinds[$0.accountGuid]?.type == kind } }
                guard let side = one?.splits.first(where: { kinds[$0.accountGuid]?.type == "EQUITY" }), let account = kinds[side.accountGuid] else { return nil }
                if account.name == unit(account.guid), let above = account.parentGuid, kinds[above]?.type == "EQUITY" { return above }
                return account.guid
            }
            return YearClosing.Past(day: date, words: entries[0].description, entries: entries.map(\.guid), income: place("INCOME"), expenses: place("EXPENSE"))
        }
        return YearClosing(parts: parts, past: past)
    }

    /// Says how many entries it made. A currency that the chosen account is not in, or more than one, gets accounts below it that are
    /// named after the currency, as in GnuCash.
    @discardableResult
    public func closeYear(on day: String, income: Guid, expenses: Guid, words: String, ids: any IDGenerator) throws -> Int {
        guard let document else { throw BookStoreError.cannotOpen }
        let parts = try yearClosing(on: day).parts, own = document.currency()?.code ?? ""
        guard !parts.isEmpty else { throw YearClosingError.nothingToClose }
        for place in [income, expenses] {
            guard let account = document.account(place) else { throw AccountEditError.unknownAccount(place) }
            guard account.type == "EQUITY" else { throw YearClosingError.notEquity }
        }
        for part in parts {
            let chosen = part.isIncome ? income : expenses, foreign = document.foreignAccounts()
            var place = chosen
            if parts.filter({ $0.isIncome == part.isIncome }).count > 1 || (foreign[chosen]?.code ?? own) != part.currency {
                let there = document.accounts().first { $0.parentGuid == chosen && $0.name == part.currency && $0.type == "EQUITY" && (foreign[$0.guid]?.code ?? own) == part.currency }
                place = there?.guid ?? ids.guid()
                if there == nil {
                    document.createAccount(
                        guid: place, name: part.currency, type: "EQUITY", parentGuid: chosen, code: "", description: part.currency, hidden: false, placeholder: false, commodityGuid: nil)
                    document.keep(place, in: part.currency)
                }
            }
            let entry = ids.guid()
            document.postTransaction(
                guid: entry, date: day, description: words,
                splits: part.accounts.map { ($0.guid, $0.balance.negated(), ids.guid()) } + [(place, part.total, ids.guid())], currency: part.currency)
            document.markClosing(entry)
        }
        try save()
        return parts.count
    }

    /// Deletes the entries that closed the books on a day.
    public func reopenYear(closedOn day: String) throws {
        guard let past = try yearClosing(on: day).past.first(where: { $0.day == day }) else { throw YearClosingError.nothingToClose }
        try deleteTransactions(past.entries)
    }
}
