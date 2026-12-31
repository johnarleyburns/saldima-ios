// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// Every rule here was found by running GnuCash 5.16 on a made-up book with many sets of options, and is held by
// Fixtures/answers/budgets.json.

/// A budget beside what really happened.
public struct BudgetBook: Sendable {
    public let budget: Budget
    /// The first day of each period and the last.
    public let periods: [(from: String, to: String)]
    public let notes: [Guid: [Int: String]]
    let book: ReportBook
    /// As they are in the book: what goes into an account is positive, so income is not.
    let amounts: [Guid: [Int: Money]]
    /// Of the account alone, for each period.
    let actual: [Guid: [Money]]
    /// What was planned for accounts in other units, in these.
    let own: [Guid: [Int: Money]]
    /// What happened in them, in these.
    let ownActual: [Guid: [Money]]
    /// Something has no price.
    let lacksPrices: Bool
    let eves: [String]
    /// Of one day, when that was asked for.
    var rates: [CommodityRef: Rate]?

    /// As if the other accounts were not there.
    public func only(_ chosen: Set<Guid>?) -> BudgetBook {
        guard let chosen else { return self }
        return BudgetBook(
            budget: budget, periods: periods, notes: notes, book: book.only(chosen), amounts: amounts.filter { chosen.contains($0.key) }, actual: actual.filter { chosen.contains($0.key) },
            own: own.filter { chosen.contains($0.key) }, ownActual: ownActual.filter { chosen.contains($0.key) }, lacksPrices: lacksPrices, eves: eves, rates: rates)
    }

    /// All of it at the prices of one day, as statements and the flow of one period have it.
    public func priced(on day: String, _ source: PriceSource) throws -> BudgetBook {
        guard let units = book.units, !(own.isEmpty && ownActual.isEmpty) else { return self }
        let rates = try units.rates(on: day, source, of: book.transactions)
        var amounts = amounts, actual = actual, lacksPrices = false
        func worth(_ amount: Money, _ account: Guid) throws -> Money {
            guard amount.num != 0, let unit = units.units[account] else { return amount }
            guard let rate = rates[unit] else {
                lacksPrices = true
                return .zero
            }
            return try rate.of(amount, coins: units.coins)
        }
        for (account, cells) in own { amounts[account] = try cells.mapValues { try worth($0, account) } }
        for (account, cells) in ownActual { actual[account] = try cells.map { try worth($0, account) } }
        return BudgetBook(budget: budget, periods: periods, notes: notes, book: book, amounts: amounts, actual: actual, own: own, ownActual: ownActual, lacksPrices: lacksPrices, eves: eves, rates: rates)
    }

    public var hasOtherUnits: Bool { book.hasOtherUnits }

    /// The day whose prices a planned statement has: the one before the period begins, so that no purchase of the period counts.
    public func eve(of period: Int) -> String { eves[period] }

    /// What one of each other unit is worth on that day.
    public func rates(on day: String, _ source: PriceSource) throws -> [(unit: String, isCurrency: Bool, worth: Money?)] { try book.rates(on: day, source) }

    /// Whether anything happened by the end in an account that is kept in something else.
    public var leavesSomeOut: Bool { lacksPrices }

    /// What is planned for an account in another unit, the way it reads: the same in all of these periods, or nil.
    public func planned(of account: Guid, _ range: ClosedRange<Int>) throws -> (amount: Money, unit: String)? {
        guard let unit = book.units?.units[account], let part = book.parts[account] else { return nil }
        let sum = try range.compactMap { own[account]?[$0] }.reduce(.zero, Money.add)
        return (part.natural(sum).normalized(), unit.id)
    }
}

public struct BudgetReportOptions: Equatable, Sendable {
    /// Of all periods, counted from 0. Nil for the whole budget.
    public var range: ClosedRange<Int>?
    /// Nil for what GnuCash takes: all but banks, cash, cards and equity.
    public var accounts: Set<Guid>?
    public var includesChildren = false
    /// Nil for all.
    public var levels: Int? = 2
    public var isFlat = false
    public var showsUnused = true
    /// Each period with all before it.
    public var addsUp = false
    /// What is before and after the chosen periods, put together.
    public var hasBefore = true
    public var hasAfter = true
    public var hasTotal = false
    /// GnuCash calls an account unused when money moved only in accounts in it that were not chosen, and hides its amounts. For the tests.
    var looksOnlyAtChosen = false

    public init() {}
}

public struct BudgetTable: Equatable, Sendable {
    public enum Column: Equatable, Sendable {
        case period(Int), before, after, total
    }

    /// Income, debts and equity are turned around, so that they read as positive.
    public struct Cell: Equatable, Sendable {
        public let budget: Money
        public let actual: Money

        public init(budget: Money, actual: Money) { (self.budget, self.actual) = (budget, actual) }

        public var difference: Money { get throws { try Money.subtract(budget, actual) } }
    }

    public struct Row: Equatable, Sendable {
        public let account: Guid
        public let name: String
        public let part: ReportPart
        public let depth: Int
        /// One for each column.
        public let cells: [Cell]
    }

    public let columns: [Column]
    public let rows: [Row]
}

extension BudgetBook {
    /// What is planned for an account: its own amount, or without one what is planned for the accounts in it.
    func planned(_ node: ReportBook.Node, _ period: Int) throws -> Money {
        if let own = amounts[node.id]?[period] { return own }
        return try node.children.reduce(.zero) { try Money.add($0, planned($1, period)) }
    }

    private func happened(_ node: ReportBook.Node, _ period: Int) throws -> Money {
        try node.children.reduce(actual[node.id]?[period] ?? .zero) { try Money.add($0, happened($1, period)) }
    }

    private func sums(_ node: ReportBook.Node, _ periods: some Sequence<Int>) throws -> BudgetTable.Cell {
        var budget = Money.zero, actual = Money.zero
        for period in periods {
            budget = try Money.add(budget, planned(node, period))
            actual = try Money.add(actual, happened(node, period))
        }
        return .init(budget: node.part.natural(budget).normalized(), actual: node.part.natural(actual).normalized())
    }

    // MARK: Budget report

    public func table(_ options: BudgetReportOptions = .init()) throws -> BudgetTable {
        guard !periods.isEmpty else { return .init(columns: [], rows: []) }
        let all = periods.indices, range = (options.range ?? all.lowerBound...(all.upperBound - 1)).clamped(to: 0...(all.upperBound - 1))
        var columns = range.map(BudgetTable.Column.period)
        if options.hasBefore, range.lowerBound > 0 { columns.insert(.before, at: 0) }
        if options.hasAfter, range.upperBound < all.upperBound - 1 { columns.append(.after) }
        let shown = columns
        if options.hasTotal { columns.append(.total) }
        func cell(_ node: ReportBook.Node, _ column: BudgetTable.Column) throws -> BudgetTable.Cell {
            switch column {
            case .period(let one): return try sums(node, options.addsUp ? 0...one : one...one)
            case .before: return try sums(node, 0..<range.lowerBound)
            case .after:
                // One period alone is a period like the others.
                if options.addsUp, range.upperBound + 2 == all.upperBound { return try sums(node, all) }
                return try sums(node, (range.upperBound + 1)..<all.upperBound)
            case .total:
                // Periods that add up have the total in the last of them.
                if options.addsUp { return try sums(node, 0...range.upperBound) }
                return try shown.map { try cell(node, $0) }.reduce(.init(budget: .zero, actual: .zero)) {
                    .init(budget: try Money.add($0.budget, $1.budget).normalized(), actual: try Money.add($0.actual, $1.actual).normalized())
                }
            }
        }
        func isChosen(_ node: ReportBook.Node, isIn: Bool) -> Bool {
            isIn && options.includesChildren || (options.accounts?.contains(node.id) ?? (node.part != .equity && !book.holding.contains(node.id)))
        }
        // In any period of the budget, and not only in the ones that are shown.
        func isUsed(_ node: ReportBook.Node, isIn: Bool) -> Bool {
            let isChosen = isChosen(node, isIn: isIn)
            if amounts[node.id]?.values.contains(where: { $0.num != 0 }) == true { return true }
            if isChosen || !options.looksOnlyAtChosen, actual[node.id]?.contains(where: { $0.num != 0 }) == true { return true }
            return node.children.contains { isUsed($0, isIn: isIn || isChosen) }
        }
        var rows: [BudgetTable.Row] = []
        func draw(_ node: ReportBook.Node, _ depth: Int, isIn: Bool) throws {
            let isChosen = isChosen(node, isIn: isIn), isUsed = options.showsUnused || isUsed(node, isIn: isIn)
            var depth = depth
            if isChosen {
                let isDeep = options.levels.map { depth >= $0 } ?? false
                if isUsed, !isDeep || options.isFlat {
                    let cells = try columns.map { try cell(node, $0) }
                    rows.append(.init(account: node.id, name: node.name, part: node.part, depth: min(depth, options.levels.map { $0 - 1 } ?? depth), cells: cells))
                }
                depth += 1
            }
            for child in node.children { try draw(child, depth, isIn: isIn || isChosen) }
        }
        for root in book.roots { try draw(root, 0, isIn: false) }
        return .init(columns: columns, rows: rows)
    }

    // MARK: Statements

    private func planned(_ range: ClosedRange<Int>?) throws -> [Guid: Money] {
        func sum(_ cells: [Int: Money]) throws -> Money { try cells.filter { range?.contains($0.key) ?? periods.indices.contains($0.key) }.values.reduce(.zero, Money.add) }
        var sums = try amounts.mapValues(sum)
        // Added up first and then turned into the currency of the book, so that nothing is rounded twice.
        if let rates, let units = book.units {
            for (account, cells) in own { if let rate = units.units[account].flatMap({ rates[$0] }) { sums[account] = try rate.of(sum(cells), coins: units.coins) } }
        }
        return sums
    }

    /// What is earned and spent if all goes as planned. It counts each amount, also one of an account whose accounts have their own.
    public func incomeStatement(_ range: ClosedRange<Int>? = nil, _ options: IncomeStatementOptions = .init()) throws -> [ReportLine] {
        try book.incomeStatement(book.balances(of: planned(range)), options)
    }

    public struct BalanceOptions: Equatable, Sendable {
        public var table = AccountTableOptions()
        /// What there was before, and what the budget adds.
        public var tellsNew = true
        /// GnuCash takes what is planned for equity off instead of adding it, and then the two sides do not agree. For the tests.
        var turnsEquity = false

        public init() {}
    }

    /// The balance sheet at the end, if all goes as planned.
    public func balanceSheet(_ options: BalanceOptions = .init()) throws -> [ReportLine] {
        guard let first = periods.first?.from else { return [] }
        let before = try book.balances { day, _ in day < first }, new = try book.balances(of: planned(nil))
        let sum = try book.balances(of: before.own.merging(new.own) { try Money.add($0, $1) })
        let earned = try Money.subtract(before.sum(.income), before.sum(.expenses)), planned = try Money.subtract(new.sum(.income), new.sum(.expenses))
        let equity = try Money.add(planned, options.turnsEquity ? new.sum(.equity).negated() : new.sum(.equity))
        // What comes in and was given no place among the assets.
        let unplaced = try Money.subtract(Money.add(options.turnsEquity ? planned : equity, new.sum(.liabilities)), new.sum(.assets))
        func part(_ part: ReportPart, _ added: Money, _ more: [ReportLine] = [], _ last: [ReportLine] = [], rest: Money = .zero, old: Money) throws -> (lines: [ReportLine], total: Money) {
            let total = try Money.add(Money.add(old, added), rest)
            let new = options.tellsNew ? more + [ReportLine(.before(part), old), ReportLine(.planned(part), added)] : []
            return ([ReportLine(.heading(part), nil)] + (try book.table(sum, [part], options.table)) + new + last + [ReportLine(.total(part), total)], total)
        }
        let assets = try part(.assets, new.sum(.assets), [], unplaced.num == 0 ? [] : [.init(.unplaced, unplaced)], rest: unplaced, old: before.sum(.assets))
        let debts = try part(.liabilities, new.sum(.liabilities), old: before.sum(.liabilities))
        let own = try part(.equity, equity, [.init(.earningsBefore, earned), .init(.earningsPlanned, planned)], old: Money.add(before.sum(.equity), earned))
        return assets.lines + debts.lines + own.lines + [.init(.liabilitiesAndEquity, try Money.add(debts.total, own.total))]
    }

    // MARK: Flow and chart

    /// One period of the accounts that no others are in, in the five parts. The amounts are as in the book.
    public func flow(_ period: Int, of chosen: Set<Guid>? = nil) throws -> [(part: ReportPart, rows: [(account: Guid, path: String, budget: Money, actual: Money)])] {
        guard periods.indices.contains(period) else { return [] }
        let paths = book.paths()
        var found: [ReportPart: [(account: Guid, path: String, budget: Money, actual: Money)]] = [:]
        func walk(_ node: ReportBook.Node) {
            if node.children.isEmpty, chosen?.contains(node.id) ?? true {
                found[node.part, default: []].append((node.id, paths[node.id] ?? node.name, amounts[node.id]?[period] ?? .zero, actual[node.id]?[period] ?? .zero))
            }
            for child in node.children { walk(child) }
        }
        for root in book.roots { walk(root) }
        return ReportPart.allCases.map { ($0, found[$0] ?? []) }
    }

    /// One account over time, as it reads.
    public func line(of account: Guid, _ range: ClosedRange<Int>, addsUp: Bool) throws -> [BudgetTable.Cell] {
        var options = BudgetReportOptions()
        (options.range, options.accounts, options.levels, options.addsUp, options.hasBefore, options.hasAfter) = (range, [account], nil, addsUp, false, false)
        return try table(options).rows.first?.cells ?? []
    }

    /// All expenses together over time.
    public func expenses(_ range: ClosedRange<Int>, addsUp: Bool) throws -> [BudgetTable.Cell] {
        try book.roots.filter { $0.part == .expenses }.reduce([]) { sums, root in
            let cells = try line(of: root.id, range, addsUp: addsUp)
            guard !sums.isEmpty else { return cells }
            return try zip(sums, cells).map { .init(budget: try Money.add($0.budget, $1.budget).normalized(), actual: try Money.add($0.actual, $1.actual).normalized()) }
        }
    }
}

extension BookStore {
    public func budgetPeriods(_ budget: Budget) throws -> [(from: String, to: String)] {
        var starts = [budget.recurrence.start]
        while starts.count <= budget.periodCount, let next = try nextInstance(budget.recurrence, after: starts[starts.count - 1]) { starts.append(next) }
        return try zip(starts, starts.dropFirst()).map { (from: $0, to: try addDays($1, -1)) }
    }

    /// As many periods of the same kind, from another day on.
    public func budgetPeriods(_ budget: Budget, from day: String) throws -> [(from: String, to: String)] {
        var days = budget.recurrence
        days.start = day
        return try budgetPeriods(Budget(guid: budget.guid, name: budget.name, description: budget.description, periodCount: budget.periodCount, recurrence: days))
    }

    /// Of one account, as they are in the book.
    public func budgetCells(_ budget: Guid, of account: Guid) throws -> [Int: Money] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.budgetCells(budget).0[account] ?? [:]
    }

    public func budgetBook(_ guid: Guid) throws -> BudgetBook {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let budget = try budget(guid) else { throw BudgetError.unknownBudget(guid) }
        let periods = try budgetPeriods(budget)
        let book = try reportBook()
        // A plan counts at the price nearest to the first day of its period, and what happened at the last one up to its end.
        let last = LedgerUnits(book.units, book.transactions, .before, only: nil)
        let units = LedgerUnits(book.units, book.transactions, .nearest, only: nil)
        var actual: [Guid: [Money]] = [:], lacksPrices = false
        for transaction in book.transactions {
            let day = String(transaction.date.prefix(10))
            guard let place = periods.firstIndex(where: { $0.from <= day && day <= $0.to }) else { continue }
            for split in transaction.splits {
                var sums = actual[split.accountGuid] ?? Array(repeating: .zero, count: periods.count)
                sums[place] = try Money.add(sums[place], units.own(split))
                actual[split.accountGuid] = sums
            }
        }
        let ownActual = actual.filter { book.foreign.contains($0.key) }
        for (account, sums) in actual where book.foreign.contains(account) {
            var turned = sums
            for (place, period) in periods.enumerated() {
                turned[place] = try last.worth(sums[place], in: account, on: period.to)
                if turned[place].num == 0 { turned[place] = try units.worth(sums[place], in: account, on: period.to) }
                if turned[place].num == 0, sums[place].num != 0 { lacksPrices = true }
            }
            actual[account] = turned
        }
        let (amounts, notes) = document.budgetCells(guid)
        var planned = amounts
        for (account, cells) in amounts where book.foreign.contains(account) {
            for (period, amount) in cells where periods.indices.contains(period) {
                let worth = try units.worth(amount, in: account, on: periods[period].from)
                if worth.num == 0, amount.num != 0 { lacksPrices = true }
                planned[account]?[period] = worth
            }
        }
        return BudgetBook(
            budget: budget, periods: periods, notes: notes, book: book, amounts: planned, actual: actual, own: amounts.filter { book.foreign.contains($0.key) }, ownActual: ownActual, lacksPrices: lacksPrices,
            eves: try periods.map { try addDays($0.from, -1) })
    }
}
