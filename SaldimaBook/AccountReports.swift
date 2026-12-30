// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// Every rule here was found by running GnuCash 5.5 on a made-up book with many sets of options,
// and is held by Fixtures/answers/reports.json.

public struct BalanceSheetOptions: Equatable, Sendable {
    public var table = AccountTableOptions()
    /// Equity after the liabilities. Elsewhere it often comes first.
    public var hasEquityLast = true
    /// Every income and expense account that the retained earnings come from.
    public var showsEarnings = false
    public var headings = Set(ReportPart.allCases)
    public var totals = Set(ReportPart.allCases)

    public init() {}
}

public struct IncomeStatementOptions: Equatable, Sendable {
    public var table = AccountTableOptions()
    public var hasIncomeFirst = true
    public var headings = Set(ReportPart.allCases)
    public var totals = Set(ReportPart.allCases)
    /// What empties a finished year is not counted.
    public var closing = EntryPattern.closing

    public init() {}
}

public struct TrialBalanceOptions: Equatable, Sendable {
    public enum Variation: String, CaseIterable, Sendable {
        case current, beforeAdjusting, workSheet
    }

    public var variation = Variation.current
    public var adjusting = EntryPattern.adjusting
    public var closing = EntryPattern.closing
    /// On the work sheet: their adjustments are not set off against each other.
    public var gross: Set<Guid> = []
    /// On the work sheet: they belong to the income statement, whatever their kind is.
    public var incomeSummary: Set<Guid> = []
    /// With what was paid, nothing has gained and both columns are even by themselves.
    public var prices = PriceSource.averageCost

    public init() {}
}

public struct EquityStatementOptions: Equatable, Sendable {
    /// Nil for all.
    public var accounts: Set<Guid>?
    public var closing = EntryPattern.closing
    public var prices = PriceSource.nearest

    public init() {}
}

public struct CashFlowOptions: Equatable, Sendable {
    /// Those whose money is followed. Nil for whatever the business has, but not what customers owe.
    public var accounts: Set<Guid>?
    /// And all accounts in them.
    public var includesChildren = false

    public init() {}
}

public enum ReportError: Error, Equatable, Sendable {
    case badPattern, tooManyColumns
}

extension ReportBook {
    // MARK: The table of accounts

    /// `limitAddsUp`: an account whose children are too deep to be shown says what is in them too.
    func table(
        _ balances: Balances, _ parts: Set<ReportPart>, _ options: AccountTableOptions, limitAddsUp: Bool = true
    ) throws -> [ReportLine] {
        var totals: [Guid: Money] = [:]
        @discardableResult
        func add(_ node: Node) throws -> Money {
            let total = try node.children.reduce(balances[node.id]) { try Money.add($0, add($1)) }
            totals[node.id] = total
            return total
        }
        for root in roots { try add(root) }

        var lines: [ReportLine] = []
        func shown(_ money: Money, isEmpty: Bool = true) -> Money? { options.blanksZeros && money.num == 0 && isEmpty ? nil : money }
        func holds(_ node: Node) -> Bool { !balances.unpriced.isEmpty && (balances.unpriced.contains(node.id) || node.children.contains(where: holds)) }
        func draw(_ node: Node, _ depth: Int) {
            let total = node.part.natural(totals[node.id] ?? .zero), own = node.part.natural(balances[node.id])
            guard options.showsUnused || total.num != 0 || holds(node) else { return }
            let children = node.children.filter { parts.contains($0.part) }
            let isLast = options.levels.map { depth + 1 >= $0 } ?? false
            let isCut = isLast && !options.isFlat
            let place = min(depth, options.levels.map { $0 - 1 } ?? depth)
            let amount: Money? = if children.isEmpty {
                shown(own, isEmpty: !holds(node))
            } else if isCut, limitAddsUp {
                shown(total)
            } else {
                switch options.parents {
                case .own: shown(own)
                case .total: shown(total)
                case .hidden: nil
                }
            }
            lines.append(.init(.account(node.id), name: node.name, depth: place, amount))
            guard !isCut else { return }
            let before = lines.count
            for child in children { draw(child, depth + 1) }
            if options.hasSubtotals, lines.count > before { lines.append(.init(.subtotal(node.id), name: node.name, depth: place, shown(total))) }
        }
        for root in roots where parts.contains(root.part) { draw(root, 0) }
        return lines
    }

    private func section(
        _ part: ReportPart, _ balances: Balances, _ options: AccountTableOptions, heading: Bool, total: Money?, before: [ReportLine] = []
    ) throws -> [ReportLine] {
        try (heading ? [ReportLine(.heading(part), nil)] : []) + table(balances, [part], options) + before
            + (total.map { [ReportLine(.total(part), $0)] } ?? [])
    }

    // MARK: Balance sheet

    public func balanceSheet(on day: String, _ options: BalanceSheetOptions = .init()) throws -> [ReportLine] {
        let balances = try balances(worthOn: day, options.table.prices) { date, _ in date <= day }
        let earnings = try Money.subtract(balances.sum(.income), balances.sum(.expenses))
        let owed = try balances.sum(.liabilities), booked = try Money.add(balances.sum(.equity), earnings)
        let gains = try self.gains(balances, on: day, options.table.prices)
        let owned = try Money.add(booked, gains)
        func lines(_ part: ReportPart, _ total: Money, before: [ReportLine] = []) throws -> [ReportLine] {
            try section(
                part, balances, options.table, heading: options.headings.contains(part), total: options.totals.contains(part) ? total : nil, before: before)
        }
        let liabilities = try lines(.liabilities, owed)
        let sources = options.showsEarnings ? try section(.income, balances, options.table, heading: true, total: balances.sum(.income)) + section(.expenses, balances, options.table, heading: true, total: balances.sum(.expenses)) : []
        let equity = try lines(.equity, owned, before: sources + (earnings.num == 0 ? [] : [.init(.earnings, earnings)]) + (try gains.rounded(toFraction: 100).num == 0 ? [] : [.init(.gains, gains)]))
        return try lines(.assets, balances.sum(.assets)) + (options.hasEquityLast ? liabilities + equity : equity + liabilities)
            + [.init(.liabilitiesAndEquity, try Money.add(owed, owned))]
    }

    // MARK: Income statement, also called profit and loss

    public func incomeStatement(from: String, to: String, _ options: IncomeStatementOptions = .init()) throws -> [ReportLine] {
        let isClosing = try closes(options.closing)
        return try incomeStatement(try balances(worthOn: to, options.table.prices) { date, transaction in date >= from && date <= to && !isClosing(transaction) }, options)
    }

    func incomeStatement(_ balances: Balances, _ options: IncomeStatementOptions) throws -> [ReportLine] {
        let sums = (income: try balances.sum(.income), expenses: try balances.sum(.expenses))
        func lines(_ part: ReportPart, _ total: Money) throws -> [ReportLine] {
            try section(part, balances, options.table, heading: options.headings.contains(part), total: options.totals.contains(part) ? total : nil)
        }
        let income = try lines(.income, sums.income), expenses = try lines(.expenses, sums.expenses)
        return (options.hasIncomeFirst ? income + expenses : expenses + income) + [.init(.net, try Money.subtract(sums.income, sums.expenses))]
    }

    // MARK: Account summary

    /// GnuCash 5.5 offers three ways to treat what is too deep, and draws the same with each: an
    /// account at the last level says what any parent says.
    public func accountSummary(on day: String, _ options: AccountTableOptions = .init()) throws -> [ReportLine] {
        try table(try balances(worthOn: day, options.prices) { date, _ in date <= day }, Set(ReportPart.allCases), options, limitAddsUp: false)
    }

    /// What the plans will move in each account.
    /// `changes` are in the unit of each account, and are worth what the price nearest to that day says.
    public func plannedSummary(_ changes: [Guid: Money], on day: String = "9999-12-31", _ options: AccountTableOptions = .init()) throws -> [ReportLine] {
        let units = LedgerUnits(units, transactions, .nearest, only: nil)
        let worth = try changes.reduce(into: [Guid: Money]()) { $0[$1.key] = try units.worth($1.value, in: $1.key, on: day) }
        return try table(Balances(own: worth, parts: parts), Set(ReportPart.allCases), options, limitAddsUp: false)
    }

    // MARK: Trial balance

    /// Two amounts for each column, debit and credit. The work sheet has five columns: before
    /// adjusting, what was adjusted, after adjusting, the income statement and the balance sheet.
    public func trialBalance(from start: String, to end: String, _ options: TrialBalanceOptions = .init()) throws -> [ReportLine] {
        let isClosing = try closes(options.closing), isAdjusting = try finds(options.adjusting)
        var columns: [(Balances, Set<ReportPart>)] = []
        let all = Set(ReportPart.allCases)
        func balances(where counts: (_ day: Substring, _ transaction: StoredTransaction) -> Bool) throws -> Balances {
            try self.balances(worthOn: end, options.prices, where: counts)
        }
        switch options.variation {
        case .current: columns = [(try balances { date, _ in date <= end }, all)]
        case .beforeAdjusting: columns = [(try balances { $0 <= end && ($0 < start || !(isClosing($1) || isAdjusting($1))) }, all)]
        case .workSheet:
            let adjusted = try balances { $0 <= end && ($0 < start || !isClosing($1)) }
            columns = [
                (try balances { $0 <= end && ($0 < start || !(isClosing($1) || isAdjusting($1))) }, all),
                (try balances { $0 <= end && $0 >= start && isAdjusting($1) && !isClosing($1) }, all), (adjusted, all),
                (adjusted, [.income, .expenses]), (adjusted, [.assets, .liabilities, .equity]),
            ]
        }
        var lines: [ReportLine] = [], sums = Array(repeating: (debit: Money.zero, credit: Money.zero), count: columns.count)
        var both: [Guid: (debit: Money, credit: Money)] = [:]
        if options.variation == .workSheet, !options.gross.isEmpty {
            for transaction in transactions where isAdjusting(transaction) && !isClosing(transaction) && (start...end).contains(String(transaction.date.prefix(10))) {
                for split in transaction.splits where options.gross.contains(split.accountGuid) && !foreign.contains(split.accountGuid) {
                    let old = both[split.accountGuid] ?? (.zero, .zero), isDebit = split.value.num > 0
                    both[split.accountGuid] = (isDebit ? try Money.add(old.debit, split.value) : old.debit, isDebit ? old.credit : try Money.subtract(old.credit, split.value))
                }
            }
        }
        func draw(_ node: Node, _ depth: Int) throws {
            var amounts: [Money?] = []
            for (index, column) in columns.enumerated() {
                let isIncome = node.part == .income || node.part == .expenses || options.incomeSummary.contains(node.id)
                let isIn = index < 3 ? column.1.contains(node.part) : isIncome == (index == 3), value = isIn ? column.0[node.id] : .zero
                var sides = (debit: value.num > 0 ? value : .zero, credit: value.num < 0 ? value.negated() : .zero)
                if index == 1, let gross = both[node.id] { sides = gross }
                amounts += [sides.debit.num == 0 ? nil : sides.debit, sides.credit.num == 0 ? nil : sides.credit]
                sums[index].debit = try Money.add(sums[index].debit, sides.debit)
                sums[index].credit = try Money.add(sums[index].credit, sides.credit)
            }
            lines.append(.init(.account(node.id), name: node.name, depth: depth, amounts: amounts))
            for child in node.children { try draw(child, depth + 1) }
        }
        for root in roots { try draw(root, 0) }
        if units != nil {
            // What other currencies and shares are worth more than they were booked for makes the columns even.
            var amounts: [Money?] = []
            for index in columns.indices {
                // The adjustments have none, nor has the income. On the last sheet it is that of the whole.
                let gains = index == 1 || index == 3 ? .zero : try Money.subtract(sums[min(index, 2)].debit, sums[min(index, 2)].credit)
                let isKnown = try gains.rounded(toFraction: 100).num != 0
                amounts += [isKnown && gains.num < 0 ? gains.negated() : nil, isKnown && gains.num > 0 ? gains : nil]
            }
            if amounts.contains(where: { $0 != nil }) {
                for index in columns.indices {
                    sums[index].debit = try Money.add(sums[index].debit, amounts[2 * index] ?? .zero)
                    sums[index].credit = try Money.add(sums[index].credit, amounts[2 * index + 1] ?? .zero)
                }
                lines.append(.init(.gains, amounts: amounts))
            }
        }
        lines.append(.init(.sums, amounts: sums.flatMap { [$0.debit, $0.credit] }))
        guard options.variation == .workSheet else { return lines }
        // The profit fills the smaller side of both, and then they are even.
        let profit = try Money.subtract(sums[3].credit, sums[3].debit), size = profit.num < 0 ? profit.negated() : profit
        let blank = [Money?](repeating: nil, count: 6), isLoss = profit.num < 0
        lines.append(.init(.net, amounts: blank + (isLoss ? [nil, size, size, nil] : [size, nil, nil, size])))
        let even = isLoss ? sums[3].debit : sums[3].credit
        lines.append(.init(.balanced, amounts: blank + [
            even, even, try isLoss ? Money.add(sums[4].debit, size) : sums[4].debit, try isLoss ? sums[4].credit : Money.add(sums[4].credit, size),
        ]))
        return lines
    }
}

extension ReportBook {
    // MARK: Equity statement

    /// How the owners' capital became what it is: the profit, what they put in and what they took.
    public func equityStatement(from: String, to: String, _ options: EquityStatementOptions = .init()) throws -> [ReportLine] {
        let isClosing = try closes(options.closing)
        if units != nil, options.accounts == nil { return try equityStatement(from: from, to: to, options.prices, isClosing) }
        func counts(_ account: Guid, _ parts: Set<ReportPart>) -> Bool {
            self.parts[account].map(parts.contains) == true && !foreign.contains(account) && options.accounts?.contains(account) ?? true
        }
        var before = Money.zero, profit = Money.zero, put = Money.zero, taken = Money.zero
        for transaction in transactions where transaction.date.prefix(10) <= to {
            let isEarlier = transaction.date.prefix(10) < from, isClosing = isClosing(transaction)
            for split in transaction.splits {
                let value = split.value
                if isEarlier, counts(split.accountGuid, [.equity, .income, .expenses]) { before = try Money.subtract(before, value) }
                guard !isEarlier, !isClosing else { continue }
                if counts(split.accountGuid, [.income, .expenses]) { profit = try Money.subtract(profit, value) }
                if counts(split.accountGuid, [.equity]) {
                    if value.num < 0 { put = try Money.subtract(put, value) } else { taken = try Money.add(taken, value) }
                }
            }
        }
        let growth = try Money.subtract(Money.add(profit, put), taken)
        return [
            .init(.capitalBefore, before), .init(.net, profit), .init(.investments, put), .init(.withdrawals, taken),
            .init(.growth, growth), .init(.capitalAfter, try Money.add(before, growth)),
        ]
    }

    /// With other currencies or shares, the capital is what everything is worth less what is owed.
    private func equityStatement(from: String, to: String, _ source: PriceSource, _ isClosing: (StoredTransaction) -> Bool) throws -> [ReportLine] {
        func capital(on day: String) throws -> Money {
            let balances = try balances(worthOn: day, source) { date, _ in date <= day }
            return try Money.subtract(balances.sum(.assets), balances.sum(.liabilities))
        }
        let before = try capital(on: addDays(from, -1)), after = try capital(on: to)
        let earned = try balances(worthOn: to, source) { $0 >= from && $0 <= to && !isClosing($1) }
        let profit = try Money.subtract(earned.sum(.income), earned.sum(.expenses))
        var sides = [Money.zero, Money.zero]
        for (index, isPut) in [true, false].enumerated() {
            // What was put in and what was taken out each by itself.
            var own: [Guid: Money] = [:], foreign: [Guid: Money] = [:]
            for transaction in transactions where transaction.date.prefix(10) >= from && transaction.date.prefix(10) <= to && !isClosing(transaction) {
                for split in transaction.splits where parts[split.accountGuid] == .equity && (split.value.num < 0) == isPut {
                    if let amount = split.guid.flatMap({ units?.amounts[$0] }) {
                        foreign[split.accountGuid] = try Money.add(foreign[split.accountGuid] ?? .zero, amount)
                    } else {
                        own[split.accountGuid] = try Money.add(own[split.accountGuid] ?? .zero, split.value)
                    }
                }
            }
            sides[index] = try (Array(own.values) + worth(of: foreign, on: to, source).values).reduce(.zero, Money.add)
        }
        let put = sides[0].negated(), taken = sides[1], growth = try Money.subtract(after, before)
        let gains = try Money.add(Money.subtract(Money.subtract(growth, profit), put), taken)
        return [.init(.capitalBefore, before), .init(.net, profit), .init(.investments, put), .init(.withdrawals, taken)]
            + (try gains.rounded(toFraction: 100).num == 0 ? [] : [.init(.gains, gains)]) + [.init(.growth, growth), .init(.capitalAfter, after)]
    }

    // MARK: Cash flow

    /// Where money came from, and where it went. Every other side of a transaction that touches the
    /// chosen accounts counts by itself, so a sale of 100 with a fee of 3 is 100 in and 3 out.
    public func cashFlow(from: String, to: String, _ options: CashFlowOptions = .init()) throws -> [ReportLine] {
        let chosen = options.accounts.map { options.includesChildren ? withChildren($0) : $0 }
            ?? Set(parts.filter { $0.value == .assets && !owing.contains($0.key) }.map(\.key))
        var came: [Guid: Money] = [:], went: [Guid: Money] = [:]
        for transaction in transactions where transaction.date.prefix(10) >= from && transaction.date.prefix(10) <= to {
            guard transaction.splits.contains(where: { chosen.contains($0.accountGuid) }) else { continue }
            for split in transaction.splits where !chosen.contains(split.accountGuid) {
                guard let value = units == nil ? split.value : try units?.worth(of: split, in: transaction) else { continue }
                if value.num < 0 {
                    came[split.accountGuid] = try Money.subtract(came[split.accountGuid] ?? .zero, value)
                } else if value.num > 0 {
                    went[split.accountGuid] = try Money.add(went[split.accountGuid] ?? .zero, value)
                }
            }
        }
        let paths = paths()
        func list(_ sums: [Guid: Money], _ heading: ReportLine.Kind, _ total: ReportLine.Kind) throws -> (lines: [ReportLine], sum: Money) {
            let sum = try sums.values.reduce(.zero, Money.add)
            let accounts = sums.map { (id: $0.key, path: paths[$0.key] ?? "", sum: $0.value) }.sorted { ($0.path, $0.id.rawValue) < ($1.path, $1.id.rawValue) }
            return ([.init(heading, nil)] + accounts.map { .init(.account($0.id), name: $0.path, $0.sum) } + [.init(total, sum)], sum)
        }
        let into = try list(came, .moneyIn, .totalIn), out = try list(went, .moneyOut, .totalOut)
        return into.lines + out.lines + [.init(.difference, try Money.subtract(into.sum, out.sum))]
    }
}

extension BookStore {
    /// The book as reports read it.
    public func reportBook() throws -> ReportBook {
        guard let document else { throw BookStoreError.cannotOpen }
        let units = document.foreignUnits()
        var transactions = try transactions()
        if let units, !units.turned.isEmpty {
            transactions = transactions.map { one in
                one.splits.contains { $0.guid.map { units.turned[$0] != nil } ?? false }
                    ? one.with(splits: one.splits.map { split in split.guid.flatMap { units.turned[$0] }.map(split.with(value:)) ?? split }) : one
            }
        }
        return ReportBook(accounts: try accounts(), transactions: transactions, foreign: Set(try foreignAccounts().keys), closing: try closingTransactions(), units: units)
    }
}
