// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A balance with everything that is planned until then.
public struct ForecastPoint: Equatable, Sendable {
    public let day: String
    public let balance: Money
    /// The least that it will be from this day to the end.
    public let lowest: Money
}

/// Something that a plan will enter.
public struct PlannedEntry: Equatable, Sendable {
    public let plan: Guid
    public let name: String
    public let day: String
    public let sides: [ScheduledSplit]
    /// A side in another currency is left out, because no price says what it gets.
    public var lacksPrice = false
}

extension BookStore {
    /// What the plans that are switched on will enter from one day to the other, in the order of the days. What should have
    /// been entered already and was not is in it too, when the first day is early enough. A formula with a letter that nobody
    /// has filled in moves nothing. GnuCash counts every one with a formula as the one before the first; here each has its own number.
    public func plannedEntries(from: String, to: String, hasDecimalComma: Bool = false) throws -> [PlannedEntry] {
        var found: [PlannedEntry] = []
        let units = try reportBook().units?.units ?? [:], own = (try bookCurrency() ?? .usd).code
        for plan in try scheduledTransactions() where plan.enabled {
            var day = try plan.last ?? addDays(plan.start, -1), left = plan.remaining, count = plan.instanceCount
            // GnuCash counts only the sides in one currency. Here the others count too, at the price nearest to the day.
            let isMixed = (plan.templateSplits + plan.formulaSplits).contains { (units[$0.accountGuid]?.id ?? own) != plan.currency }
            func sides(_ day: String, _ count: Int) throws -> (sides: [ScheduledSplit], lacksPrice: Bool) {
                if plan.isPlain || !plan.canEnter || !plan.asks.isEmpty || !isMixed && plan.formulaSplits.isEmpty { return (plan.templateSplits, false) }
                if let sides = try self.sides(
                    of: .init(scheduledTransactionGuid: plan.guid, name: plan.name, date: day, action: .needsApproval, count: count), hasDecimalComma: hasDecimalComma) { return (sides, false) }
                return (plan.templateSplits.filter { (units[$0.accountGuid]?.id ?? own) == plan.currency }, isMixed)
            }
            // A plan for each day of thirty years is as far as anybody looks.
            for _ in 0..<11_000 {
                if left == 0 { break }
                left = left.map { $0 - 1 }
                guard let next = try nextInstance(plan.recurrences, after: day), next <= to else { break }
                if case .date(let end) = plan.end, next > end { break }
                day = next
                if next >= from {
                    let (sides, lacksPrice) = try sides(next, count)
                    found.append(.init(plan: plan.guid, name: plan.name, day: next, sides: sides, lacksPrice: lacksPrice))
                }
                count += 1
            }
        }
        return found.sorted { ($0.day, $0.name, $0.plan.rawValue) < ($1.day, $1.name, $1.plan.rawValue) }
    }

    /// The balance of these accounts together at the end of each step, with what is in the book and what is planned.
    /// GnuCash counts what is planned for the very first day twice. With `countsFirstDayTwice` it is the same here, for the tests.
    public func forecast(
        of accounts: Set<Guid>, from: String, to: String, _ step: ChartOptions.Step = .day, _ prices: PriceSource = .nearest, hasDecimalComma: Bool = false, countsFirstDayTwice: Bool = false
    ) throws -> [ForecastPoint] {
        let days = ReportBook.points(from: from, to: to, step, isFlow: true).map(\.to)
        guard !days.isEmpty else { return [] }
        // By day and unit, as each is worth something else on another day.
        let book = try reportBook(), units = LedgerUnits(book.units, book.transactions, prices, only: nil)
        var changes: [String: [CommodityRef?: Money]] = [:], first: String?
        for transaction in book.transactions {
            let day = String(transaction.date.prefix(10))
            for side in transaction.splits where accounts.contains(side.accountGuid) {
                first = min(first ?? day, day)
                guard day <= to else { continue }
                let unit = units.foreign(side.accountGuid)
                changes[day, default: [:]][unit] = try Money.add(changes[day]?[unit] ?? .zero, units.own(side))
            }
        }
        // What was planned before there was anything in the accounts is no debt of today.
        let planned = try plannedEntries(from: min(first ?? from, from), to: to, hasDecimalComma: hasDecimalComma)
        for entry in planned {
            for side in entry.sides where accounts.contains(side.accountGuid) {
                let unit = units.foreign(side.accountGuid), amount = side.quantity ?? side.value
                for _ in 0..<(countsFirstDayTwice && entry.day == from ? 2 : 1) {
                    changes[entry.day, default: [:]][unit] = try Money.add(changes[entry.day]?[unit] ?? .zero, amount)
                }
            }
        }
        var held: [CommodityRef?: Money] = [:], balances: [Money] = [], next = 0
        let changed = changes.keys.sorted()
        for day in days {
            while next < changed.count, changed[next] <= day {
                for (unit, amount) in changes[changed[next]] ?? [:] { held[unit] = try Money.add(held[unit] ?? .zero, amount) }
                next += 1
            }
            balances.append(try held.reduce(Money.zero) { try Money.add($0, units.worth($1.value, of: $1.key, on: day)) }.normalized())
        }
        var lowest = balances
        for index in lowest.indices.dropLast().reversed() where ReportBook.compare(lowest[index + 1], lowest[index]) == .orderedAscending { lowest[index] = lowest[index + 1] }
        return days.indices.map { ForecastPoint(day: days[$0], balance: balances[$0], lowest: lowest[$0]) }
    }

    /// What the plans will move in each account, in its own unit.
    public func plannedChanges(from: String, to: String, hasDecimalComma: Bool = false) throws -> [Guid: Money] {
        var sums: [Guid: Money] = [:]
        for entry in try plannedEntries(from: from, to: to, hasDecimalComma: hasDecimalComma) {
            for side in entry.sides { sums[side.accountGuid] = try Money.add(sums[side.accountGuid] ?? .zero, side.quantity ?? side.value) }
        }
        return sums.mapValues { $0.normalized() }
    }
}
