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
        let spans = periods.map { (from: earlier($0.from), to: earlier($0.to)) }
        // An account in euros is planned in euros.
        let units = LedgerUnits(book.units, book.transactions, .nearest, only: nil)
        var sums: [Guid: [Money]] = [:]
        for transaction in book.transactions where !book.isMarkedClosing(transaction.guid) {
            let day = String(transaction.date.prefix(10))
            guard let place = spans.firstIndex(where: { $0.from <= day && day <= $0.to }) else { continue }
            for split in transaction.splits where [.income, .expenses].contains(book.parts[split.accountGuid]) {
                var own = sums[split.accountGuid] ?? Array(repeating: .zero, count: spans.count)
                own[place] = try Money.add(own[place], units.own(split))
                sums[split.accountGuid] = own
            }
        }
        return try sums.flatMap { account, months -> [BookStore.BudgetAmountEdit] in
            guard isEven else { return months.enumerated().filter { $0.element.num != 0 }.map { .init(accountGuid: account, periodIndex: $0.offset, amount: $0.element.normalized()) } }
            let total = try months.reduce(.zero, Money.add)
            guard total.num != 0 else { return [] }
            let unit = book.units.map { $0.units[account] ?? $0.base }, coins = unit.map { $0.space == "CURRENCY" ? Money.coins(of: $0.id) : 100 } ?? ownCoins
            let share = try Self.share(of: total, among: Int64(months.count), coins)
            return months.indices.map { .init(accountGuid: account, periodIndex: $0, amount: share) }
        }
    }

    /// To the smallest coin, half up.
    private static func share(of total: Money, among count: Int64, _ coins: Int64) throws -> Money {
        let whole = try Money.parseHalfUp(total.formatted(fraction: coins), fraction: coins), sum = whole.num * (coins / whole.denom), size = abs(sum)
        let share = (size + count / 2) / count
        return try Money(num: sum < 0 ? -share : share, denom: coins)
    }
}
