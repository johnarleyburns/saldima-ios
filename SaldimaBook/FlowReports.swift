// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What a balance did in a time.
public struct BalancePeriod: Equatable, Sendable {
    public let from: String, to: String
    /// Of all evenings.
    public let average: Money
    public let highest: Money, lowest: Money
    public let gained: Money, lost: Money
}

extension ReportBook {
    /// The balance of these accounts together, from step to step. Empty when nothing happened in them.
    public func averageBalances(
        of chosen: Set<Guid>, from: String, to: String, _ step: ChartOptions.Step = .month, leavesOutInner: Bool = false, cents: Int64 = 100
    ) throws -> [BalancePeriod] {
        let periods = Self.points(from: from, to: to, step, isFlow: true)
        guard !periods.isEmpty else { return [] }
        var balance = Money.zero, changes: [String: Money] = [:], flows = [(gained: Money, lost: Money)](repeating: (.zero, .zero), count: periods.count)
        var happened = false
        for transaction in transactions {
            let day = String(transaction.date.prefix(10))
            guard day <= to else { continue }
            let sides = transaction.splits.filter { chosen.contains($0.accountGuid) && !foreign.contains($0.accountGuid) }
            guard !sides.isEmpty else { continue }
            let sum = try sides.map(\.value).reduce(.zero, Money.add)
            guard day >= from, let index = periods.firstIndex(where: { day <= $0.to }) else {
                balance = try Money.add(balance, sum)
                continue
            }
            happened = true
            changes[day] = try Money.add(changes[day] ?? .zero, sum)
            // Only from one of them to another.
            if leavesOutInner, transaction.splits.count == 2, sides.count == 2 { continue }
            for side in sides {
                if side.value.num > 0 { flows[index].gained = try Money.add(flows[index].gained, side.value) }
                else { flows[index].lost = try Money.add(flows[index].lost, side.value.negated()) }
            }
        }
        guard happened else { return [] }
        let days = changes.keys.sorted()
        var next = 0
        return try periods.enumerated().map { index, period in
            let first = period.from ?? period.to
            var sum = Money.zero, highest: Money?, lowest: Money?, since = first
            /// The balance stayed the same for these evenings.
            func stay(_ count: Int) throws {
                guard count > 0 else { return }
                sum = try Money.add(sum, Money.multiply(balance, Money(num: Int64(count), denom: 1)))
                highest = highest.map { Self.compare($0, balance) == .orderedAscending ? balance : $0 } ?? balance
                lowest = lowest.map { Self.compare($0, balance) == .orderedDescending ? balance : $0 } ?? balance
            }
            while next < days.count, days[next] <= period.to {
                try stay(Self.daysApart(since, days[next]))
                since = days[next]
                balance = try Money.add(balance, changes[days[next]] ?? .zero)
                next += 1
            }
            try stay(Self.daysApart(since, period.to) + 1)
            let count = Self.daysApart(first, period.to) + 1
            return BalancePeriod(
                from: first, to: period.to, average: try Ratio(num: Int128(count), denom: 1).divide(sum, cents: cents), highest: highest ?? .zero, lowest: lowest ?? .zero,
                gained: flows[index].gained.normalized(), lost: flows[index].lost.normalized())
        }
    }

    /// What came into these accounts from all others, and what went out to them.
    public func cashFlowOverTime(of chosen: Set<Guid>, from: String, to: String, _ step: ChartOptions.Step = .month) throws -> ChartData {
        let periods = Self.points(from: from, to: to, step, isFlow: true)
        var came = [Money](repeating: .zero, count: periods.count), went = came
        for transaction in transactions {
            let day = String(transaction.date.prefix(10))
            guard day >= from, let index = periods.firstIndex(where: { day <= $0.to }), transaction.splits.contains(where: { chosen.contains($0.accountGuid) }) else { continue }
            for side in transaction.splits where !chosen.contains(side.accountGuid) && !foreign.contains(side.accountGuid) {
                if side.value.num < 0 { came[index] = try Money.add(came[index], side.value.negated()) } else { went[index] = try Money.add(went[index], side.value) }
            }
        }
        guard (came + went).contains(where: { $0.num != 0 }) else { return .nothing }
        let net = try zip(came, went).map(Money.subtract)
        return ChartData(
            points: periods,
            series: [
                .init(name: .moneyIn, amounts: came.map { $0.normalized() }, shares: []), .init(name: .moneyOut, amounts: went.map { $0.normalized() }, shares: []),
                .init(name: .net, amounts: net, shares: []),
            ],
            totals: net)
    }

    /// Income or expenses for each day of the week, Sunday first, the way they read.
    public func weekdays(_ part: ReportPart, of chosen: Set<Guid>? = nil, from: String, to: String) throws -> [Money] {
        var sums = [Money](repeating: .zero, count: 7)
        for transaction in transactions {
            let day = String(transaction.date.prefix(10))
            guard day >= from, day <= to else { continue }
            for side in transaction.splits where parts[side.accountGuid] == part && chosen?.contains(side.accountGuid) != false && !foreign.contains(side.accountGuid) {
                guard let date = Self.date(day) else { continue }
                let index = Self.utc.component(.weekday, from: date) - 1
                sums[index] = try Money.add(sums[index], side.value)
            }
        }
        return sums.map { part.natural($0).normalized() }
    }

    static func daysApart(_ first: String, _ last: String) -> Int {
        guard let first = date(first), let last = date(last) else { return 0 }
        return days(first, last)
    }
}
