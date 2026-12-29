// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// Every rule here was found by running GnuCash 5.16 on a made-up book with many sets of options, and is held by
// Fixtures/answers/columns.json.

public struct ColumnOptions: Equatable, Sendable {
    /// Nil for all.
    public var levels: Int?
    /// An account with others in it says what is in all of them, and what is in itself on a line of its own.
    /// Without this it says only that, and the sum stands below.
    public var addsUp = true
    public var showsUnused = true
    public var blanksZeros = false
    public var headings = Set(ReportPart.allCases)
    public var totals = Set(ReportPart.allCases)
    public var isNewestFirst = true
    /// An income statement also with a column for all the days.
    public var hasWhole = false
    /// Where the worth of other currencies and shares comes from.
    public var prices = PriceSource.nearest
    /// More are refused before anything is counted.
    public var mostColumns = Int.max

    public init() {}
}

/// A statement with a column for each period, or for each day.
public struct ColumnTable: Equatable, Sendable {
    public struct Column: Equatable, Sendable {
        public let from: String
        /// A balance sheet is of one day, and both are the same.
        public let to: String
    }

    public let columns: [Column]
    public let lines: [ReportLine]
}

extension ReportBook {
    private func table(_ columns: [Balances], _ part: ReportPart, _ options: ColumnOptions) throws -> [ReportLine] {
        var totals: [Guid: [Money]] = [:]
        @discardableResult
        func add(_ node: Node) throws -> [Money] {
            var sums = columns.map { $0[node.id] }
            for child in node.children {
                for (index, amount) in try add(child).enumerated() { sums[index] = try Money.add(sums[index], amount) }
            }
            totals[node.id] = sums
            return sums
        }
        for root in roots { try add(root) }

        var lines: [ReportLine] = []
        func holds(_ node: Node) -> Bool { columns.contains { $0.unpriced.contains(node.id) } || node.children.contains(where: holds) }
        let hasUnpriced = columns.contains { !$0.unpriced.isEmpty }
        func shown(_ amounts: [Money]) -> [Money?] { amounts.map { options.blanksZeros && $0.num == 0 ? nil : part.natural($0) } }
        func draw(_ node: Node, _ depth: Int) {
            let total = totals[node.id] ?? [], own = columns.map { $0[node.id] }
            guard options.showsUnused || total.contains(where: { $0.num != 0 }) || hasUnpriced && holds(node) else { return }
            let children = node.children.filter { $0.part == part }
            let isLast = options.levels.map { depth >= $0 } ?? false
            lines.append(.init(.account(node.id), name: node.name, depth: depth, amounts: shown(options.addsUp ? total : own)))
            guard !children.isEmpty else { return }
            if !isLast {
                if options.addsUp, own.contains(where: { $0.num != 0 }) { lines.append(.init(.account(node.id), name: node.name, depth: depth + 1, amounts: shown(own))) }
                for child in children { draw(child, depth + 1) }
            }
            if !options.addsUp { lines.append(.init(.subtotal(node.id), name: node.name, depth: depth, amounts: shown(total))) }
        }
        for root in roots where root.part == part { draw(root, 1) }
        return lines
    }

    private func section(_ columns: [Balances], _ part: ReportPart, _ options: ColumnOptions, total: [Money], before: [ReportLine] = []) throws -> [ReportLine] {
        try (options.headings.contains(part) ? [ReportLine(.heading(part), amounts: columns.map { _ in nil })] : []) + table(columns, part, options) + before
            + (options.totals.contains(part) ? [.init(.total(part), amounts: blanked(total, options))] : [])
    }

    private func blanked(_ amounts: [Money], _ options: ColumnOptions) -> [Money?] { amounts.map { options.blanksZeros && $0.num == 0 ? nil : $0 } }

    /// The first day, a day after each step, and the last day.
    public func balanceSheets(from: String, to: String, every step: ChartOptions.Step, _ options: ColumnOptions = .init()) throws -> ColumnTable {
        var days = Self.points(from: from, to: to, step, isFlow: false).map(\.to)
        guard days.count <= options.mostColumns else { throw ReportError.tooManyColumns }
        if options.isNewestFirst { days.reverse() }
        let columns = try days.map { day in try balances(worthOn: day, options.prices) { date, _ in date <= day } }
        let earnings = try columns.map { try Money.subtract($0.sum(.income), $0.sum(.expenses)) }
        let owed = try columns.map { try $0.sum(.liabilities) }
        let booked = try zip(columns, earnings).map { try Money.add($0.sum(.equity), $1) }
        // What other currencies and shares are worth more than they were booked for, so that both sides are the same.
        let gains = try zip(columns, zip(owed, booked)).map { try units == nil ? .zero : Money.subtract(Money.subtract($0.sum(.assets), $1.0), $1.1) }
        let owned = try zip(booked, gains).map(Money.add), hasGains = try gains.contains { try $0.rounded(toFraction: 100).num != 0 }
        let lines = try section(columns, .assets, options, total: columns.map { try $0.sum(.assets) }) + section(columns, .liabilities, options, total: owed)
            + section(columns, .equity, options, total: owned, before: (earnings.allSatisfy { $0.num == 0 } ? [] : [.init(.earnings, amounts: blanked(earnings, options))]) + (hasGains ? [.init(.gains, amounts: blanked(gains, options))] : []))
            + (options.totals.isEmpty ? [] : [.init(.liabilitiesAndEquity, amounts: blanked(try zip(owed, owned).map(Money.add), options))])
        return .init(columns: days.map { .init(from: $0, to: $0) }, lines: lines)
    }

    /// GnuCash counts what empties a finished year here, though not in its other income statements, so that such a year has no profit.
    /// This does so only without a pattern.
    public func incomeStatements(
        from: String, to: String, every step: ChartOptions.Step, closing: EntryPattern? = .closing, _ options: ColumnOptions = .init()
    ) throws -> ColumnTable {
        var spans = Self.points(from: from, to: to, step, isFlow: true).map { ColumnTable.Column(from: $0.from ?? from, to: $0.to) }
        guard spans.count <= options.mostColumns else { throw ReportError.tooManyColumns }
        if options.isNewestFirst { spans.reverse() }
        if options.hasWhole, spans.count > 1 { spans.insert(.init(from: from, to: to), at: options.isNewestFirst ? 0 : spans.count) }
        let isClosing = try closing.map(closes) ?? { _ in false }
        let columns = try spans.map { span in try balances(worthOn: span.to, options.prices) { date, transaction in date >= span.from && date <= span.to && !isClosing(transaction) } }
        let income = try columns.map { try $0.sum(.income) }, expenses = try columns.map { try $0.sum(.expenses) }
        let lines = try section(columns, .income, options, total: income) + section(columns, .expenses, options, total: expenses)
            + [.init(.net, amounts: blanked(try zip(income, expenses).map(Money.subtract), options))]
        return .init(columns: spans, lines: lines)
    }
}
