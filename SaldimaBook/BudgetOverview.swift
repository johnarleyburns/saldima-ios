// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A budget as a person looks at it on a phone: what was planned, what happened, and nothing said twice.
public struct BudgetOverview: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let account: Guid
        public let name: String
        /// Income, debts and equity read as positive. Nil when nothing is planned.
        public let planned: Money?
        /// With the accounts in it that have no plan of their own.
        public let happened: Money
        public let note: String
    }

    public struct Section: Equatable, Sendable {
        public let part: ReportPart
        public let planned: Money
        public let happened: Money
        public let rows: [Row]
    }

    public let sections: [Section]
}

public enum BudgetChange: Sendable {
    case adding(Money)
    case percent(Int64)
}

extension BudgetBook {
    /// Income and expenses first, and the others only when something is planned for them.
    public func overview(_ range: ClosedRange<Int>) throws -> BudgetOverview {
        let shown = range.clamped(to: 0...max(0, periods.count - 1))
        func own(_ node: ReportBook.Node) -> Bool { amounts[node.id]?.values.isEmpty == false }
        func hasPlan(_ node: ReportBook.Node) -> Bool { own(node) || node.children.contains(where: hasPlan) }
        func alone(_ node: ReportBook.Node) throws -> Money { try shown.reduce(.zero) { try Money.add($0, periods.indices.contains($1) ? actual[node.id]?[$1] ?? .zero : .zero) } }
        /// Without what has a plan of its own, which has a row of its own.
        func happened(_ node: ReportBook.Node) throws -> Money {
            try node.children.filter { !own($0) }.reduce(alone(node)) { try Money.add($0, happened($1)) }
        }
        func whole(_ node: ReportBook.Node) throws -> Money { try node.children.reduce(alone(node)) { try Money.add($0, whole($1)) } }
        var sections: [BudgetOverview.Section] = []
        for part in [ReportPart.income, .expenses, .assets, .liabilities, .equity] {
            var rows: [BudgetOverview.Row] = []
            func walk(_ node: ReportBook.Node, isCovered: Bool) throws {
                let note = shown.count == 1 ? notes[node.id]?[shown.lowerBound] ?? "" : ""
                if own(node) {
                    let planned = shown.compactMap { amounts[node.id]?[$0] }
                    rows.append(.init(
                        account: node.id, name: node.name, planned: planned.isEmpty ? nil : part.natural(try planned.reduce(.zero, Money.add)).normalized(),
                        happened: part.natural(try happened(node)).normalized(), note: note))
                } else if !isCovered, part == .income || part == .expenses, case let sum = try alone(node), sum.num != 0 || !note.isEmpty {
                    rows.append(.init(account: node.id, name: node.name, planned: nil, happened: part.natural(sum).normalized(), note: note))
                }
                for child in node.children { try walk(child, isCovered: isCovered || own(node)) }
            }
            let roots = book.roots.filter { $0.part == part }
            for root in roots { try walk(root, isCovered: false) }
            guard !rows.isEmpty, part == .income || part == .expenses || roots.contains(where: hasPlan) else { continue }
            var plan = Money.zero, real = Money.zero
            for root in roots {
                for period in shown { plan = try Money.add(plan, planned(root, period)) }
                real = try Money.add(real, whole(root))
            }
            sections.append(.init(part: part, planned: part.natural(plan).normalized(), happened: part.natural(real).normalized(), rows: rows))
        }
        return .init(sections: sections)
    }

    /// What was earned and spent one year before each period, for a new budget. With `isEven` each period gets the same.
    public func lastYear(isEven: Bool, coins ownCoins: Int64 = 100) throws -> [BookStore.BudgetAmountEdit] {
        func earlier(_ day: String) -> String {
            let year = (Int(day.prefix(4)) ?? 1) - 1, rest = String(day.dropFirst(4))
            return String(repeating: "0", count: max(0, 4 - String(year).count)) + String(year) + (rest == "-02-29" ? "-02-28" : rest)
        }
        return try past(periods.map { (from: earlier($0.from), to: earlier($0.to)) }, isEven: isEven, coins: ownCoins)
    }

    /// What happened in these days, one for each period, as a plan. Of everything that was earned and spent, or of one account with
    /// those inside it that are kept in the same. Without a number of `digits`, amounts stay as they are.
    public func past(_ spans: [(from: String, to: String)], isEven: Bool, digits: Int? = nil, of account: Guid? = nil, coins ownCoins: Int64 = 100) throws -> [BookStore.BudgetAmountEdit] {
        // An account in euros is planned in euros.
        let units = LedgerUnits(book.units, book.transactions, .nearest, only: nil)
        func unit(_ account: Guid) -> CommodityRef? { book.units.map { $0.units[account] ?? $0.base } }
        var inside: Set<Guid>?
        if let account, let node = book.roots.lazy.compactMap({ Self.find(account, in: $0) }).first {
            func ids(_ node: ReportBook.Node) -> [Guid] { [node.id] + node.children.flatMap(ids) }
            inside = Set(ids(node).filter { unit($0) == unit(account) })
        }
        var sums: [Guid: [Money]] = [:]
        for transaction in book.transactions where !book.isMarkedClosing(transaction.guid) {
            let day = String(transaction.date.prefix(10))
            guard let place = spans.firstIndex(where: { $0.from <= day && day <= $0.to }) else { continue }
            for split in transaction.splits where inside?.contains(split.accountGuid) ?? [.income, .expenses].contains(book.parts[split.accountGuid]) {
                let owner = account ?? split.accountGuid
                var own = sums[owner] ?? Array(repeating: .zero, count: spans.count)
                own[place] = try Money.add(own[place], units.own(split))
                sums[owner] = own
            }
        }
        return try sums.flatMap { account, months -> [BookStore.BudgetAmountEdit] in
            let coins = unit(account).map { $0.space == "CURRENCY" ? Money.coins(of: $0.id) : 100 } ?? ownCoins
            var months = months
            if isEven {
                let total = try months.reduce(.zero, Money.add)
                months = Array(repeating: try Self.share(of: total, among: Int64(months.count), coins), count: months.count)
            }
            // Nothing is no plan, and takes away what there was.
            return try months.enumerated().map {
                let amount = try digits.map { [month = $0.element] in try Self.rounded(month, digits: $0, coins) } ?? $0.element
                return .init(accountGuid: account, periodIndex: $0.offset, amount: amount.num == 0 ? nil : amount.normalized())
            }
        }
    }

    private static func find(_ account: Guid, in node: ReportBook.Node) -> ReportBook.Node? {
        node.id == account ? node : node.children.lazy.compactMap { find(account, in: $0) }.first
    }

    /// 947.20 is 900, 950 or 947, half up.
    private static func rounded(_ amount: Money, digits: Int, _ coins: Int64) throws -> Money {
        let whole = try amount.roundedHalfUp(toFraction: coins), size = abs(whole.num * (coins / whole.denom))
        var step: Int64 = 1, limit: Int64 = 10
        for _ in 1..<max(2, min(digits, 9)) where digits > 1 { limit *= 10 }
        while size / step >= limit { step *= 10 }
        let new = (size + step / 2) / step * step
        return try Money(num: amount.num < 0 ? -new : new, denom: coins)
    }

    /// Every plan of an account made larger or smaller: by an amount, or by thousandths of a percent.
    public func changed(_ account: Guid, in chosen: [Int], by change: BudgetChange, _ cells: [Int: Money], coins: Int64) throws -> [BookStore.BudgetAmountEdit] {
        try chosen.compactMap { period in
            switch change {
            case .adding(let more): return .init(accountGuid: account, periodIndex: period, amount: try Money.add(cells[period] ?? .zero, more).normalized())
            case .percent(let thousandths):
                guard let old = cells[period] else { return nil }
                let new = try Money.multiply(old, Money(num: 100_000 + thousandths, denom: 100_000))
                return .init(accountGuid: account, periodIndex: period, amount: try new.roundedHalfUp(toFraction: coins).normalized())
            }
        }
    }

    /// To the smallest coin, half up.
    private static func share(of total: Money, among count: Int64, _ coins: Int64) throws -> Money {
        let whole = try Money.parseHalfUp(total.formatted(fraction: coins), fraction: coins), sum = whole.num * (coins / whole.denom), size = abs(sum)
        let share = (size + count / 2) / count
        return try Money(num: sum < 0 ? -share : share, denom: coins)
    }
}
