// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// How a chart is made. The words and the first choices are GnuCash's.
public struct ChartOptions: Equatable, Sendable {
    /// From one point to the next.
    public enum Step: String, CaseIterable, Sendable { case day, week, twoWeeks, month, quarter, halfYear, year }
    public enum Order: String, CaseIterable, Sendable { case amount, code, name }

    /// Nil for all. What is deeper is added up in the account of the last level.
    public var levels: Int? = 2
    /// Nil for all of the kind.
    public var accounts: Set<Guid>?
    public var order = Order.amount
    /// The rest is one, "Other".
    public var maximum = 8
    public var step = Step.month
    /// Amounts for each day or month instead of the whole.
    public var average: Step?
    public var hasLongNames = false
    /// Where the worth of other currencies and shares comes from.
    public var prices = PriceSource.nearest

    public init() {}
}

/// The numbers of a chart.
public struct ChartData: Equatable, Sendable {
    public enum Name: Hashable, Sendable {
        case account(Guid)
        /// A currency, or a kind of shares.
        case unit(CommodityRef)
        case other
        case part(ReportPart)
        case moneyIn, moneyOut
        /// Assets less debts, income less expenses, or money in less money out.
        case net
    }

    public struct Series: Equatable, Sendable {
        public let name: Name
        /// One for each point, rounded.
        public let amounts: [Money]
        /// Of each point's total, much finer than anybody shows it, so that it is rounded only once. Empty where the parts of a whole make no sense, because one is negative.
        public let shares: [Money]
    }

    /// A balance is of the evening of the last day.
    public struct Point: Equatable, Sendable {
        public let from: String?
        public let to: String
    }

    public let points: [Point]
    public let series: [Series]
    /// Of each point.
    public let totals: [Money]

    public static let nothing = ChartData(points: [], series: [], totals: [])
}

extension ReportBook {
    /// The accounts of one kind from step to step: what is in them, or what went through them for income and expenses.
    public func overTime(
        _ part: ReportPart, from: String, to: String, _ options: ChartOptions = ChartOptions(), cents: Int64 = 100,
        order: @escaping Order = { $0.localizedCompare($1) }
    ) throws -> ChartData {
        let isFlow = part == .income || part == .expenses
        let points = Self.points(from: from, to: to, options.step, isFlow: isFlow)
        var over = Ratio.one
        if isFlow, let average = options.average {
            over = try Self.count(average, from, to).divided(by: Self.count(options.step, from, to))
            // A day has no part in a month.
            if over.num <= over.denom { over = .one }
        }
        let lines = try lines(part, points, options).filter { $0.amounts.contains { $0.num != 0 } }
        return try data(points, lines, options, over, cents: cents, order: order)
    }

    /// How the whole is divided between the accounts of one kind, on a day or in a time. What is negative has no part in it.
    public func shares(
        _ part: ReportPart, from: String?, to: String, _ options: ChartOptions = ChartOptions(), cents: Int64 = 100,
        order: @escaping Order = { $0.localizedCompare($1) }
    ) throws -> ChartData {
        let points = [ChartData.Point(from: from, to: to)]
        let over = try from.flatMap { from in try options.average.map { try Self.count($0, from, to) } } ?? .one
        let lines = try lines(part, points, options).filter { $0.amounts[0].num > 0 }
        return try data(points, lines, options, over, cents: cents, order: order)
    }

    /// The assets, by what they are kept in: a currency, or a kind of shares.
    public func byUnit(on day: String, base: CommodityRef, _ options: ChartOptions = ChartOptions(), cents: Int64 = 100, names: [CommodityRef: String] = [:]) throws -> ChartData {
        let points = [ChartData.Point(from: nil, to: day)]
        var sums: [CommodityRef: Money] = [:]
        for (id, amounts) in try own(points, options.prices) where parts[id] == .assets && options.accounts?.contains(id) != false {
            let unit = units?.units[id] ?? base
            sums[unit] = try Money.add(sums[unit] ?? .zero, amounts[0])
        }
        let lines: [Line] = sums.filter { $0.value.num > 0 }.map { (.unit($0.key), [$0.value.normalized()]) }
        return try data(points, lines, options, .one, cents: cents) { one, other in one < other ? .orderedAscending : one == other ? .orderedSame : .orderedDescending } sort: { lines in
            func unit(_ line: Line) -> CommodityRef { if case .unit(let unit) = line.name { unit } else { base } }
            func name(_ line: Line) -> String { names[unit(line)].flatMap { $0.isEmpty ? nil : $0 } ?? unit(line).id }
            return try lines.sorted { one, other in
                let (first, second) = (unit(one).id, unit(other).id)
                switch options.order {
                case .code: return first < second
                case .name: return (name(one).lowercased(), first) < (name(other).lowercased(), second)
                case .amount:
                    let gap = try Money.subtract(one.amounts[0], other.amounts[0])
                    return gap.num == 0 ? first < second : gap.num > 0
                }
            }
        }
    }

    /// Assets, debts, and what is left.
    public func netWorth(from: String, to: String, _ step: ChartOptions.Step = .month, _ prices: PriceSource = .nearest) throws -> ChartData {
        try both(.assets, .liabilities, Self.points(from: from, to: to, step, isFlow: false), prices)
    }

    /// Income, expenses, and what is left.
    public func incomeAndExpenses(from: String, to: String, _ step: ChartOptions.Step = .month, _ prices: PriceSource = .nearest) throws -> ChartData {
        try both(.income, .expenses, Self.points(from: from, to: to, step, isFlow: true), prices)
    }

    // MARK: -

    private typealias Line = (name: ChartData.Name, amounts: [Money])

    private func both(_ plus: ReportPart, _ minus: ReportPart, _ points: [ChartData.Point], _ prices: PriceSource) throws -> ChartData {
        var sums = [plus: [Money](repeating: .zero, count: points.count), minus: [Money](repeating: .zero, count: points.count)]
        for (id, amounts) in try own(points, prices) {
            guard let part = parts[id], let sum = sums[part] else { continue }
            sums[part] = try zip(sum, amounts).map(Money.add)
        }
        // In the book income is negative and an expense is not.
        func read(_ part: ReportPart) -> [Money] { (sums[part] ?? []).map { (plus == .income ? $0.negated() : $0).normalized() } }
        let (first, second) = (read(plus), read(minus)), net = try zip(first, second).map(Money.add)
        guard (first + second).contains(where: { $0.num != 0 }) else { return .nothing }
        return ChartData(
            points: points,
            series: [
                .init(name: .part(plus), amounts: first, shares: []), .init(name: .part(minus), amounts: second, shares: []),
                .init(name: .net, amounts: net, shares: []),
            ],
            totals: net)
    }

    private func data(
        _ points: [ChartData.Point], _ lines: [Line], _ options: ChartOptions, _ over: Ratio, cents: Int64, order: @escaping Order,
        sort: (([Line]) throws -> [Line])? = nil
    ) throws -> ChartData {
        guard !lines.isEmpty else { return .nothing }
        // Negative parts make no whole, also when they would be hidden in "Other".
        let isWhole = !lines.contains { $0.amounts.contains { $0.num < 0 } }
        var kept = try sort?(lines) ?? sorted(lines, options, order: order)
        func add(_ lines: some Sequence<Line>) throws -> [Money] {
            try lines.reduce([Money](repeating: .zero, count: points.count)) { sums, line in try zip(sums, line.amounts).map(Money.add) }
        }
        let totals = try add(kept)
        if kept.count > options.maximum, options.maximum > 0 {
            let rest = try add(kept[(options.maximum - 1)...])
            kept = kept.prefix(options.maximum - 1) + [(.other, rest)]
        }
        return ChartData(
            points: points,
            series: try kept.map { line in
                .init(
                    name: line.name, amounts: try line.amounts.map { try over.divide($0, cents: cents) },
                    shares: isWhole ? try zip(line.amounts, totals).map { try Self.share($0, of: $1) } : [])
            },
            totals: try totals.map { try over.divide($0, cents: cents) })
    }

    private static func share(_ part: Money, of whole: Money) throws -> Money {
        guard whole.num != 0 else { return .zero }
        return try Ratio(num: Int128(whole.num) * Int128(part.denom), denom: Int128(whole.denom)).divide(Money(num: part.num, denom: 1), cents: 1_000_000_000)
    }

    private func sorted(_ lines: [Line], _ options: ChartOptions, order: @escaping Order) throws -> [Line] {
        func id(_ line: Line) -> Guid? { if case .account(let id) = line.name { id } else { nil } }
        let paths = paths()
        func path(_ line: Line) -> String { id(line).flatMap { paths[$0] } ?? "" }
        switch options.order {
        case .name:
            let names = options.hasLongNames ? paths : names()
            func name(_ line: Line) -> String { id(line).flatMap { names[$0] } ?? "" }
            return lines.sorted {
                let result = order(name($0), name($1))
                return (result == .orderedSame ? order(path($0), path($1)) : result) == .orderedAscending
            }
        case .code:
            let codes = codes()
            func code(_ line: Line) -> String { id(line).flatMap { codes[$0] } ?? "" }
            return lines.sorted {
                let result = order(code($0), code($1))
                return (result == .orderedSame ? order(path($0), path($1)) : result) == .orderedAscending
            }
        case .amount:
            let sums = try lines.map { line in (line, try line.amounts.reduce(.zero, Money.add)) }
            return sums.sorted {
                let result = Self.compare($1.1, $0.1)
                return (result == .orderedSame ? order(path($0.0), path($1.0)) : result) == .orderedAscending
            }.map(\.0)
        }
    }

    public func names() -> [Guid: String] {
        var names: [Guid: String] = [:]
        func walk(_ node: Node) {
            names[node.id] = node.name
            for child in node.children { walk(child) }
        }
        for root in roots { walk(root) }
        return names
    }

    /// One for each chosen account down to the last level, the way it reads.
    private func lines(_ part: ReportPart, _ points: [ChartData.Point], _ options: ChartOptions) throws -> [Line] {
        let own = try own(points, options.prices), nothing = [Money](repeating: .zero, count: points.count)
        func all(_ node: Node) throws -> [Money] {
            try node.children.reduce(own[node.id] ?? nothing) { sums, child in try zip(sums, all(child)).map(Money.add) }
        }
        var lines: [Line] = []
        func walk(_ node: Node, _ level: Int) throws {
            if node.part == part, options.accounts?.contains(node.id) != false {
                let amounts = try level == options.levels ? all(node) : own[node.id] ?? nothing
                lines.append((.account(node.id), amounts.map { part.natural($0).normalized() }))
            }
            guard level != options.levels else { return }
            for child in node.children { try walk(child, level + 1) }
        }
        for root in roots { try walk(root, 1) }
        return lines
    }

    /// What is in each account by itself, as the book has it. The entries that GnuCash marked as closing a year are not income.
    /// Other currencies and shares are what they are worth at the end of each time.
    private func own(_ points: [ChartData.Point], _ prices: PriceSource) throws -> [Guid: [Money]] {
        var sums: [Guid: [Money]] = [:]
        for transaction in transactions {
            let day = String(transaction.date.prefix(10))
            guard let index = points.firstIndex(where: { day <= $0.to }) else { continue }
            if let from = points[index].from, day < from || isMarkedClosing(transaction.guid) { continue }
            for split in transaction.splits {
                let isForeign = foreign.contains(split.accountGuid)
                guard let amount = isForeign ? split.guid.flatMap({ units?.amounts[$0] }) : split.value else { continue }
                let sum = sums[split.accountGuid]?[index] ?? .zero
                sums[split.accountGuid, default: [Money](repeating: .zero, count: points.count)][index] = try Money.add(sum, amount)
            }
        }
        guard let first = points.first, first.from == nil else { return try worth(of: sums, points, prices) }
        // What is in an account is all that came before.
        return try worth(of: sums.mapValues { amounts in
            var sum = Money.zero
            return try amounts.map { amount in
                sum = try Money.add(sum, amount)
                return sum
            }
        }, points, prices)
    }

    private func worth(of sums: [Guid: [Money]], _ points: [ChartData.Point], _ prices: PriceSource) throws -> [Guid: [Money]] {
        guard let units, sums.contains(where: { foreign.contains($0.key) }) else { return sums }
        let rates = try points.map { try units.rates(on: $0.to, prices, of: transactions) }
        var found = sums
        for (account, amounts) in sums where foreign.contains(account) {
            guard let unit = units.units[account] else { continue }
            // Nothing says what one without a price is worth.
            found[account] = try zip(amounts, rates).map { try $1[unit]?.of($0, coins: units.coins) ?? .zero }
        }
        return found
    }

    // MARK: Days

    /// A time ends on the day before the next one starts. Balances are of the days themselves, and always of the last one.
    static func points(from: String, to: String, _ step: ChartOptions.Step, isFlow: Bool) -> [ChartData.Point] {
        guard let first = date(from), let last = date(to), first <= last else { return [] }
        var days: [Date] = []
        // The steps are counted from the first day, so that the 31st comes back after a shorter month.
        while let next = utc.date(byAdding: step.unit, value: step.size * days.count, to: first), next <= last { days.append(next) }
        if !isFlow {
            if days.last != last { days.append(last) }
            return days.map { .init(from: nil, to: text($0)) }
        }
        return days.indices.map { index in
            .init(from: text(days[index]), to: index + 1 < days.count ? text(days[index + 1].addingTimeInterval(-86400)) : to)
        }
    }

    static func date(_ day: String) -> Date? {
        let numbers = day.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        return DateComponents(calendar: utc, year: numbers[0], month: numbers[1], day: numbers[2]).date
    }

    /// How many days, months or years a time has, both days with it. A part of a month is a part of its own length.
    static func count(_ step: ChartOptions.Step, _ from: String, _ to: String) throws -> Ratio {
        guard let first = date(from), let end = date(to)?.addingTimeInterval(86400), first < end else { return .one }
        func place(_ date: Date) -> Ratio {
            let parts = utc.dateComponents([.year, .month, .day], from: date), year = parts.year ?? 0
            if step == .year {
                let start = DateComponents(calendar: utc, year: year, month: 1, day: 1).date ?? date
                let next = DateComponents(calendar: utc, year: year + 1, month: 1, day: 1).date ?? date
                return Ratio(num: Int128(days(start, date)), denom: Int128(max(1, days(start, next)))).adding(year)
            }
            let length = utc.range(of: .day, in: .month, for: date)?.count ?? 30
            return Ratio(num: Int128((parts.day ?? 1) - 1), denom: Int128(length)).adding(year * 12 + (parts.month ?? 1))
        }
        switch step {
        case .day, .week, .twoWeeks: return Ratio(num: Int128(days(first, end)), denom: Int128(step.size))
        case .month, .quarter, .halfYear, .year:
            let (one, other) = (place(first), place(end))
            return Ratio(num: other.num * one.denom - one.num * other.denom, denom: one.denom * other.denom * Int128(step == .year ? 1 : step.size))
        }
    }

    static func days(_ first: Date, _ last: Date) -> Int { Int((last.timeIntervalSince(first) / 86400).rounded()) }

    /// Positive, and never rounded.
    struct Ratio: Equatable {
        let num, denom: Int128

        static let one = Ratio(num: 1, denom: 1)

        init(num: Int128, denom: Int128) {
            var (a, b) = (num.magnitude, denom.magnitude)
            while b != 0 { (a, b) = (b, a % b) }
            let common = max(1, Int128(a))
            (self.num, self.denom) = (num / common, denom / common)
        }

        func adding(_ whole: Int) -> Ratio { Ratio(num: num + Int128(whole) * denom, denom: denom) }
        func divided(by other: Ratio) -> Ratio { Ratio(num: num * other.denom, denom: denom * other.num) }

        /// Half goes to the even cent.
        func divide(_ money: Money, cents: Int64) throws -> Money {
            guard num != 0 else { return .zero }
            let part = Ratio(num: Int128(money.num) * denom, denom: Int128(money.denom) * num)
            let (scaled, overflow) = part.num.multipliedReportingOverflow(by: Int128(cents))
            guard !overflow else { throw MoneyError.overflow }
            // The sign may stand below the line, when a share is of a negative whole.
            let isNegative = (scaled < 0) != (part.denom < 0)
            let (above, below) = (scaled.magnitude, part.denom.magnitude)
            var (whole, rest) = above.quotientAndRemainder(dividingBy: below)
            rest *= 2
            if rest > below || rest == below && whole % 2 == 1 { whole += 1 }
            guard whole <= UInt128(Int64.max) else { throw MoneyError.overflow }
            return try Money(num: isNegative ? -Int64(whole) : Int64(whole), denom: cents).normalized()
        }
    }
}

extension ChartOptions.Step {
    var unit: Calendar.Component {
        switch self {
        case .day, .week, .twoWeeks: .day
        case .month, .quarter, .halfYear, .year: .month
        }
    }

    var size: Int {
        switch self {
        case .day, .month: 1
        case .week: 7
        case .twoWeeks: 14
        case .quarter: 3
        case .halfYear: 6
        case .year: 12
        }
    }
}
