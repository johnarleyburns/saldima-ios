// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// GnuCash's Transaction Report, on which its General Ledger and its Reconciliation Report stand too. Every rule here
// was found by running GnuCash 5.5 on a made-up book with many sets of options, and is held by Fixtures/answers/ledger.json.

public struct LedgerOptions: Equatable, Sendable {
    public enum Key: String, CaseIterable, Sendable {
        case none, account, accountCode, date, reconciledDay, state, register, otherAccount, otherAccountCode
        case amount, description, number, memo, notes

        /// Lines with the same one can stand together. No two amounts belong together.
        public var makesGroups: Bool {
            switch self {
            case .none, .register, .amount: false
            default: true
            }
        }

        var isDate: Bool { self == .date || self == .reconciledDay }
        var isAccount: Bool { self == .account || self == .accountCode }
    }

    public enum Period: String, CaseIterable, Sendable {
        case none, day, week, month, quarter, year
    }

    public struct Sort: Equatable, Sendable {
        public var key: Key
        public var isDescending = false
        /// For a date: what is added up together.
        public var period = Period.month
        /// For anything else.
        public var hasSubtotals: Bool

        public init(_ key: Key, isDescending: Bool = false, period: Period = .month, hasSubtotals: Bool = true) {
            (self.key, self.isDescending, self.period, self.hasSubtotals) = (key, isDescending, period, hasSubtotals)
        }

        var makesGroups: Bool { key.isDate ? period != .none : hasSubtotals && key.makesGroups }
    }

    public enum Day: String, CaseIterable, Sendable {
        case posted, reconciled, entered
    }

    public enum Voids: String, CaseIterable, Sendable {
        case without, only, with
    }

    public enum Closing: String, CaseIterable, Sendable {
        case without, only, with
    }

    /// Which amounts are turned round to read as positive.
    public enum Signs: String, CaseIterable, Sendable {
        case asInTheBook, incomeAndExpenses, creditAccounts
    }

    /// Words to look for, or a pattern.
    public struct Search: Equatable, Sendable {
        public var text = ""
        public var isRegularExpression = false
        /// Finds what does not have them.
        public var excludes = false
        public var ignoresCase = false

        public init(_ text: String = "") { self.text = text }

        func matcher() throws -> (([String]) -> Bool)? {
            guard !text.isEmpty else { return nil }
            var pattern = EntryPattern(text, isCaseSensitive: !ignoresCase)
            pattern.isRegularExpression = isRegularExpression
            guard let matches = pattern.matcher() else { throw ReportError.badPattern }
            let excludes = excludes
            return { $0.contains(where: matches) != excludes }
        }
    }

    /// Whose lines are listed.
    public var accounts: Set<Guid> = []
    public var first = Sort(.account)
    public var second = Sort(.register, hasSubtotals: false)
    public var day = Day.posted
    public var signs = Signs.creditAccounts
    /// Only lines with one of these on the other side.
    public var with: Set<Guid>?
    /// No lines with one of these on the other side.
    public var without: Set<Guid>?
    /// In the full name of the account.
    public var accountSearch = Search()
    /// In the description, the notes or the memo.
    public var search = Search()
    /// "n", "c" or "y". Nil for all.
    public var state: String?
    public var voids = Voids.without
    public var closing = Closing.without
    /// With the other lines of each transaction below it.
    public var hasOtherSides = false
    /// Sales, purchases and tax instead of the amount of the line, and each transaction only once.
    public var tax: TaxOptions?
    /// Where the worth of other currencies and shares comes from.
    public var prices = PriceSource.nearest
    /// Each account in its own currency or in shares, and a total for each of these.
    public var keepsUnits = false
    /// What was voided counts as nothing, not as what it was.
    var hasVoidsAsNothing = false

    public init(accounts: Set<Guid> = []) { self.accounts = accounts }

    /// As GnuCash starts each of them.
    public static func transactions(_ accounts: Set<Guid>) -> LedgerOptions { LedgerOptions(accounts: accounts) }

    public static func generalLedger(_ accounts: Set<Guid>) -> LedgerOptions {
        var options = LedgerOptions(accounts: accounts)
        options.first = Sort(.accountCode)
        return options
    }

    public static func reconciliation(_ accounts: Set<Guid>) -> LedgerOptions {
        var options = LedgerOptions(accounts: accounts)
        (options.first, options.second, options.day) = (Sort(.state), Sort(.date, period: .none), .reconciled)
        return options
    }

    /// GnuCash's Register: an account as its page shows it.
    public static func register(_ accounts: Set<Guid>) -> LedgerOptions {
        var options = LedgerOptions(accounts: accounts)
        (options.first, options.voids, options.closing, options.hasVoidsAsNothing) = (Sort(.none), .with, .with, true)
        return options
    }

    /// Whether each line follows the one before it in its account, so that the balance can be carried from the top.
    var carriesBalance: Bool {
        first.key.isAccount && first.hasSubtotals && (second.key == .register || second.key == .date) && !second.isDescending
            && !hasOtherSides && day == .posted && search.text.isEmpty && state == nil && voids == .without
    }
}

public struct LedgerLine: Equatable, Sendable {
    /// What the lines of a group have in common.
    public enum Group: Hashable, Sendable {
        case account(Guid)
        /// The other side is more than one line.
        case split
        /// The first and the last day.
        case period(LedgerOptions.Period, from: String, to: String)
        case state(String)
        case text(String)
    }

    public enum Kind: Equatable, Sendable {
        /// Level 0 is the outer group.
        case heading(Int, Group)
        case entry
        /// Another line of the transaction above it.
        case otherSide
        case total(Int, Group)
        case grandTotal
    }

    public enum Other: Hashable, Sendable {
        case account(Guid), split
    }

    public let kind: Kind
    public var transaction: Guid?
    public var day = "", entered = "", number = "", description = "", memo = "", notes = "", state = ""
    /// Nil while it is not reconciled.
    public var reconciled: String?
    public var account: Guid?
    public var other: Other?
    /// As in the book: what comes in is positive.
    public var amount: Money?
    /// The way it reads, with the signs that were chosen.
    public var shown: Money?
    /// What came in and what went out, for a total.
    public var moneyIn: Money?, moneyOut: Money?
    /// Of the account after this line, or before the first one, the way it reads.
    public var balance: Money?
    /// Since the start of the inner group, of the outer group, and of the report.
    public var runningInner: Money?, runningOuter: Money?, runningGrand: Money?
    /// One for each column of a tax statement. Nil where there is nothing of that kind.
    public var columns: [Money?] = []
    /// What moved in the account's own unit, the way it reads, where the report is in another one.
    public var own: Held?
    /// What its amounts are in, where that is not what the report is in.
    public var unit: String?
    public var isShares = false
    /// How many shares, or how much of another currency, and the price of one in the currency of the entry.
    public var count: Money?, price: Money?, priceCurrency: String?

    public struct Held: Equatable, Sendable {
        public let amount: Money
        public let unit: String
        public let isCurrency: Bool
    }

    /// Whether what is shown of a total has the other sign than in the book.
    var isTurned = false

    init(_ kind: Kind) { self.kind = kind }

    mutating func set(_ unit: CommodityRef?) { if let unit { (self.unit, isShares) = (unit.id, unit.space != "CURRENCY") } }
}

/// The sums of each group, one row for each outer and one column for each inner group.
public struct LedgerSummary: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let group: LedgerLine.Group
        public let amounts: [Money?]
        public let total: Money
        /// Of all columns, also those without an amount.
        public let average: Money?
    }

    public let columns: [LedgerLine.Group]
    public let rows: [Row]
    /// Of each column.
    public let sums: [Money]
    public let total: Money
    public let average: Money?
}

/// What only this report asks of a transaction.
public struct TransactionDetails: Equatable, Sendable {
    public let number: String
    public let notes: String
    /// The day, here.
    public let entered: String

    public init(number: String = "", notes: String = "", entered: String = "") {
        (self.number, self.notes, self.entered) = (number, notes, entered)
    }
}

extension ReportBook {
    /// Compares names and texts. The usual one is that of the phone's language.
    public typealias Order = @Sendable (String, String) -> ComparisonResult

    struct Entry {
        let transaction: StoredTransaction
        let split: StoredSplit
        let details: TransactionDetails
        let day: String
        let reconciled: String?
        let amount: Money
        let other: LedgerLine.Other?
        var balance = Money.zero

        init(
            transaction: StoredTransaction, split: StoredSplit, details: TransactionDetails, day: String, reconciled: String?, amount: Money,
            other: LedgerLine.Other?, balance: Money = .zero
        ) {
            (self.transaction, self.split, self.details, self.day, self.reconciled) = (transaction, split, details, day, reconciled)
            (self.amount, self.other, self.balance) = (amount, other, balance)
        }

        init(_ transaction: StoredTransaction, _ split: StoredSplit, _ details: TransactionDetails, amount: Money) {
            self.init(
                transaction: transaction, split: split, details: details, day: String(transaction.date.prefix(10)), reconciled: ReportBook.day(split),
                amount: amount, other: nil)
        }

        var others: [StoredSplit] { transaction.splits.filter { $0.guid != split.guid } }
    }

    public func ledger(
        from: String, to: String, _ options: LedgerOptions, details: [Guid: TransactionDetails],
        order: @escaping Order = { $0.localizedCompare($1) }
    ) throws -> [LedgerLine] {
        let paths = paths()
        let units = LedgerUnits(units, transactions, options.prices, only: options.tax == nil && !options.keepsUnits ? onlyRef(of: options.accounts) : nil, keepsUnits: options.keepsUnits)
        var (entries, balances, before) = try chosen(from: from, to: to, options, details: details, paths: paths, units, order: order)
        let sorts = [options.first, options.second]
        // The order of the register holds wherever the keys are the same.
        for sort in sorts.reversed() { entries = try sorted(entries, by: sort, paths: paths, order: order) }
        let taxed = options.tax.map(taxColumns) ?? [], taxUnits = LedgerUnits(self.units, transactions, .nearest, only: nil)
        if options.tax != nil {
            var seen: Set<Guid> = []
            entries = entries.filter { seen.insert($0.transaction.guid).inserted }
        }

        let levels = sorts.filter(\.makesGroups), carries = options.carriesBalance
        var lines: [LedgerLine] = [], open: [LedgerLine.Group] = [], sums = Array(repeating: UnitSums(), count: levels.count), grand = UnitSums()
        func unit(_ account: Guid) -> CommodityRef? { options.keepsUnits ? units.foreign(account) : nil }
        func close(to level: Int) {
            while open.count > level {
                let depth = open.count - 1
                lines += sums[depth].lines(.total(depth, open.removeLast()))
                sums[depth] = UnitSums()
            }
        }
        for entry in entries {
            let groups = levels.map { group(of: entry, $0) }
            if let changed = groups.indices.first(where: { $0 >= open.count || open[$0] != groups[$0] }) {
                close(to: changed)
                for level in changed..<groups.count {
                    open.append(groups[level])
                    var heading = LedgerLine(.heading(level, groups[level]))
                    if level == 0, carries { heading.balance = read(try units.worth(before[entry.split.accountGuid] ?? .zero, in: entry.split.accountGuid, on: entry.day), entry.split.accountGuid, options.signs) }
                    heading.set(unit(entry.split.accountGuid))
                    lines.append(heading)
                }
            }
            let ref = unit(entry.split.accountGuid)
            let turned = isTurned(entry.split.accountGuid, options.signs)
            for level in sums.indices { try sums[level].of(ref) { try $0.add(entry.amount, isTurned: turned) } }
            try grand.of(ref) { try $0.add(entry.amount, isTurned: turned) }
            var line = try self.line(.entry, entry, options.signs)
            if let tax = options.tax {
                let amounts = try taxAmounts(entry.transaction, tax, taxed, taxUnits)
                line.columns = amounts.map { $0?.normalized() }
                for level in sums.indices { try sums[level].of(nil) { try $0.add(amounts) } }
                try grand.of(nil) { try $0.add(amounts) }
            }
            line.own = units.held(entry.split, isTurned: turned)
            line.set(ref)
            if let trade = try units.trade(entry.split, in: entry.transaction) { (line.count, line.price, line.priceCurrency) = (trade.count.normalized(), trade.price?.normalized(), trade.currency) }
            line.runningInner = levels.count > 1 ? sums[1].sum(ref) : nil
            line.runningOuter = sums.first?.sum(ref)
            line.runningGrand = grand.sum(ref)
            lines.append(line)
            guard options.hasOtherSides else { continue }
            for split in entry.transaction.splits where split.guid != entry.split.guid {
                var other = try self.line(.otherSide, Entry(
                    transaction: entry.transaction, split: split, details: entry.details, day: entry.day, reconciled: Self.day(split),
                    amount: entry.transaction.voided ? units.voided(split) : try units.worth(units.own(split), in: split.accountGuid, on: entry.day), other: nil,
                    balance: split.guid.flatMap { balances[$0] } ?? .zero), options.signs)
                other.own = units.held(split, isTurned: isTurned(split.accountGuid, options.signs))
                other.set(unit(split.accountGuid))
                if let trade = try units.trade(split, in: entry.transaction) { (other.count, other.price, other.priceCurrency) = (trade.count.normalized(), trade.price?.normalized(), trade.currency) }
                lines.append(other)
            }
        }
        close(to: 0)
        if !entries.isEmpty { lines += grand.lines(.grandTotal) }
        return lines
    }

    /// The totals of a ledger beside each other, always from first to last. Nil when nothing was added up.
    public func ledgerSummary(
        of lines: [LedgerLine], _ options: LedgerOptions, cents: Int64 = 100, isAsShown: Bool = true, order: @escaping Order = { $0.localizedCompare($1) }
    ) throws -> LedgerSummary? {
        let keys = [options.first, options.second].filter(\.makesGroups).map(\.key)
        var cells: [LedgerLine.Group: [LedgerLine.Group: Money]] = [:], totals: [LedgerLine.Group: Money] = [:], columns: Set<LedgerLine.Group> = []
        var inner: [(group: LedgerLine.Group, amount: Money)] = []
        for line in lines {
            switch line.kind {
            case .total(1, let group): inner.append((group, line.amount ?? .zero))
            case .total(_, let group):
                // A month can come twice, when the lines are in the order of their reconciling.
                totals[group] = try Money.add(totals[group] ?? .zero, line.amount ?? .zero)
                for one in inner {
                    columns.insert(one.group)
                    cells[group, default: [:]][one.group] = try Money.add(cells[group]?[one.group] ?? .zero, one.amount)
                }
                inner = []
            default: break
            }
        }
        guard !totals.isEmpty else { return nil }
        let paths = paths(), codes = codes()
        func sorted(_ groups: some Sequence<LedgerLine.Group>, _ key: LedgerOptions.Key) -> [LedgerLine.Group] {
            groups.sorted { one, other in
                let ranks = (Self.rank(one, key), Self.rank(other, key))
                if ranks.0 != ranks.1 { return ranks.0 < ranks.1 }
                let isByCode = key == .accountCode || key == .otherAccountCode
                func text(_ group: LedgerLine.Group) -> String {
                    switch group {
                    case .account(let id): (isByCode ? codes[id] : paths[id]) ?? ""
                    case .period(_, let from, _): from
                    case .text(let text): text
                    case .split, .state: ""
                    }
                }
                let result = order(text(one), text(other))
                if result == .orderedSame, case .account(let id) = one, case .account(let otherId) = other {
                    return order(paths[id] ?? "", paths[otherId] ?? "") == .orderedAscending
                }
                return result == .orderedAscending
            }
        }
        let wide = keys.count > 1 ? sorted(columns, keys[1]) : []
        func average(_ money: Money) throws -> Money? {
            wide.count < 2 ? nil : try Money.multiply(money, Money(num: 1, denom: Int64(wide.count))).rounded(toFraction: cents).normalized()
        }
        /// A row reads like its total in the ledger, and so do its parts.
        var turnedGroups: Set<LedgerLine.Group> = []
        for line in lines { if case .total(0, let group) = line.kind, line.isTurned, isAsShown { turnedGroups.insert(group) } }
        let isTurned = isAsShown && lines.last?.isTurned == true
        func add(_ parts: some Sequence<Money>) throws -> Money {
            let sum = try parts.reduce(.zero, Money.add)
            return isTurned ? sum.negated().normalized() : sum
        }
        let total = try add(totals.values)
        return LedgerSummary(
            columns: wide,
            rows: try sorted(totals.keys, keys[0]).map { group in
                func read(_ money: Money) -> Money { turnedGroups.contains(group) ? money.negated().normalized() : money }
                let total = read(totals[group] ?? .zero)
                return .init(group: group, amounts: wide.map { cells[group]?[$0].map(read) }, total: total, average: try average(total))
            },
            sums: try wide.map { column in try add(cells.values.compactMap { $0[column] }) }, total: total, average: try average(total))
    }

    // MARK: -

    struct Sums {
        var columns: [Money?] = []
        var sum = Money.zero, moneyIn = Money.zero, moneyOut = Money.zero
        /// All of its lines are turned round to read, so it is too.
        var isTurned = true

        mutating func add(_ money: Money, isTurned: Bool) throws {
            self.isTurned = self.isTurned && isTurned
            sum = try Money.add(sum, money)
            if money.num > 0 { moneyIn = try Money.add(moneyIn, money) } else { moneyOut = try Money.add(moneyOut, money.negated()) }
        }

        mutating func add(_ more: [Money?]) throws {
            columns = columns.isEmpty ? more : try zip(columns, more).map { one, other in one == nil && other == nil ? nil : try Money.add(one ?? .zero, other ?? .zero) }
        }

        func line(_ kind: LedgerLine.Kind) -> LedgerLine {
            var line = LedgerLine(kind)
            (line.amount, line.shown, line.moneyIn, line.moneyOut) = (sum.normalized(), (isTurned ? sum.negated() : sum).normalized(), moneyIn.normalized(), moneyOut.normalized())
            line.isTurned = isTurned
            line.columns = columns.map { $0?.normalized() }
            return line
        }
    }

    /// The same for each unit by itself. Nil is the currency of the report, which stands first.
    struct UnitSums {
        private var parts: [(unit: CommodityRef?, sums: Sums)] = []

        mutating func of(_ unit: CommodityRef?, _ change: (inout Sums) throws -> Void) rethrows {
            if let place = parts.firstIndex(where: { $0.unit == unit }) { return try change(&parts[place].sums) }
            var new = Sums()
            try change(&new)
            parts.insert((unit, new), at: unit == nil ? 0 : parts.count)
        }

        func sum(_ unit: CommodityRef?) -> Money { parts.first { $0.unit == unit }?.sums.sum ?? .zero }

        func lines(_ kind: LedgerLine.Kind) -> [LedgerLine] {
            parts.map { part in
                var line = part.sums.line(kind)
                line.set(part.unit)
                return line
            }
        }
    }

    /// What has several other sides stands before all names, and after all codes.
    private static func rank(_ group: LedgerLine.Group, _ key: LedgerOptions.Key) -> Int {
        switch group {
        case .split: key == .otherAccountCode ? 1 : -1
        case .state(let state): ["v": 0, "y": 1, "c": 2, "n": 3][state] ?? 4
        default: 0
        }
    }

    static func day(_ split: StoredSplit) -> String? { split.reconcileState == "y" ? split.reconcileDate.map { localDay($0) } : nil }

    private func chosen(
        from: String, to: String, _ options: LedgerOptions, details: [Guid: TransactionDetails], paths: [Guid: String], _ units: LedgerUnits, order: @escaping Order
    ) throws -> (entries: [Entry], balances: [Guid: Money], before: [Guid: Money]) {
        let named = try options.accountSearch.matcher(), said = try options.search.matcher()
        let accounts = options.accounts.filter { account in (named.map { $0([paths[account] ?? ""]) } ?? true) }
        // The balances of the other sides are asked for too.
        let counted = options.hasOtherSides ? Set(paths.keys) : accounts
        var entries: [Entry] = []
        for transaction in transactions {
            let sides = transaction.splits.filter { counted.contains($0.accountGuid) }
            if sides.isEmpty { continue }
            let more = details[transaction.guid] ?? TransactionDetails(), day = String(transaction.date.prefix(10))
            for split in sides {
                let others = transaction.splits.filter { $0.guid != split.guid }
                entries.append(Entry(
                    transaction: transaction, split: split, details: more, day: day, reconciled: Self.day(split),
                    amount: transaction.voided && !options.hasVoidsAsNothing ? units.voided(split) : try units.worth(units.own(split), in: split.accountGuid, on: day),
                    other: others.count > 1 ? .split : others.first.map { .account($0.accountGuid) }))
            }
        }
        entries.sort { precedes($0, $1, order) }
        var balances: [Guid: Money] = [:], bySide: [Guid: Money] = [:], before: [Guid: Money] = [:]
        for index in entries.indices {
            let account = entries[index].split.accountGuid
            // The balance is kept in the account's own unit, and turned at each day's price.
            let balance = try Money.add(balances[account] ?? .zero, units.own(entries[index].split))
            balances[account] = balance
            entries[index].balance = try units.worth(balance, in: account, on: entries[index].day)
            if entries[index].day < from { before[account] = balance }
            if options.hasOtherSides, let side = entries[index].split.guid { bySide[side] = entries[index].balance }
        }
        let wanted = entries.filter { entry in
            guard accounts.contains(entry.split.accountGuid) else { return false }
            let transaction = entry.transaction, isClosing = isMarkedClosing(transaction.guid)
            let isInTime = switch options.day {
            case .posted: (from...to).contains(entry.day)
            case .entered: (from...to).contains(entry.details.entered)
            // What is not reconciled yet has no such day, and stays.
            case .reconciled: entry.reconciled.map { (from...to).contains($0) } ?? true
            }
            let isThere = switch options.voids {
            case .without: !transaction.voided
            case .only: transaction.voided
            case .with: true
            }
            let isKind = switch options.closing {
            case .without: !isClosing
            case .only: isClosing
            case .with: true
            }
            return isInTime && isThere && isKind && (options.state ?? entry.split.reconcileState) == entry.split.reconcileState
                && (options.with.map { with in entry.others.contains { with.contains($0.accountGuid) } } ?? true)
                && !(options.without.map { without in entry.others.contains { without.contains($0.accountGuid) } } ?? false)
                && (said.map { $0([transaction.description, entry.details.notes, entry.split.memo]) } ?? true)
        }
        return (wanted, bySide, before)
    }

    /// The order of GnuCash's register.
    private func precedes(_ one: Entry, _ other: Entry, _ order: Order) -> Bool {
        if one.day != other.day { return one.day < other.day }
        if one.transaction.guid != other.transaction.guid {
            let closes = (isMarkedClosing(one.transaction.guid), isMarkedClosing(other.transaction.guid))
            if closes.0 != closes.1 { return closes.1 }
            let numbers = Self.compare(number: one.details.number, other.details.number)
            if numbers != .orderedSame { return numbers == .orderedAscending }
            if one.details.entered != other.details.entered { return one.details.entered < other.details.entered }
            let texts = order(one.transaction.description, other.transaction.description)
            return texts == .orderedSame ? one.transaction.guid.description < other.transaction.guid.description : texts == .orderedAscending
        }
        let memos = order(one.split.memo, other.split.memo)
        if memos != .orderedSame { return memos == .orderedAscending }
        if one.split.reconcileState != other.split.reconcileState { return one.split.reconcileState < other.split.reconcileState }
        let values = Self.compare(one.split.value, other.split.value)
        if values != .orderedSame { return values == .orderedAscending }
        return (one.split.guid?.description ?? "") < (other.split.guid?.description ?? "")
    }

    func inRegisterOrder(_ transactions: [StoredTransaction], _ details: [Guid: TransactionDetails], _ order: Order) -> [StoredTransaction] {
        transactions.map { Entry($0, $0.splits[0], details[$0.guid] ?? TransactionDetails(), amount: .zero) }
            .sorted { precedes($0, $1, order) }.map(\.transaction)
    }

    static func compare(number one: String, _ other: String) -> ComparisonResult {
        let numbers = (Int(one.prefix(while: \.isNumber)) ?? 0, Int(other.prefix(while: \.isNumber)) ?? 0)
        if numbers.0 != numbers.1 { return numbers.0 < numbers.1 ? .orderedAscending : .orderedDescending }
        return one == other ? .orderedSame : one < other ? .orderedAscending : .orderedDescending
    }

    static func compare(_ one: Money, _ other: Money) -> ComparisonResult {
        let (left, right) = (one.num.multipliedFullWidth(by: other.denom), other.num.multipliedFullWidth(by: one.denom))
        return left == right ? .orderedSame : left < right ? .orderedAscending : .orderedDescending
    }

    /// The day of a moment such as "2026-01-31 18:00:00 +0000", where the phone is.
    static func localDay(_ moment: String, in zone: TimeZone = .current) -> String {
        guard moment.count == 25, let date = try? Date(moment.prefix(10) + "T" + moment.dropFirst(11).prefix(8) + "Z", strategy: .iso8601) else {
            return String(moment.prefix(10))
        }
        return text(date.addingTimeInterval(Double(zone.secondsFromGMT(for: date))))
    }

    private func sorted(_ entries: [Entry], by sort: LedgerOptions.Sort, paths: [Guid: String], order: @escaping Order) throws -> [Entry] {
        if sort.key == .register { return sort.isDescending ? entries.reversed() : entries }
        let compare: (Entry, Entry) -> ComparisonResult
        func texts(_ text: @escaping (Entry) -> String) -> (Entry, Entry) -> ComparisonResult { { order(text($0), text($1)) } }
        func plain<Value: Comparable>(_ value: @escaping (Entry) -> Value) -> (Entry, Entry) -> ComparisonResult {
            { value($0) == value($1) ? .orderedSame : value($0) < value($1) ? .orderedAscending : .orderedDescending }
        }
        let codes = codes()
        switch sort.key {
        case .none, .register: return entries
        case .account: compare = texts { paths[$0.split.accountGuid] ?? "" }
        // Accounts with the same code, or with none, still stand one after the other.
        case .accountCode:
            compare = { one, other in
                let ids = (one.split.accountGuid, other.split.accountGuid), result = order(codes[ids.0] ?? "", codes[ids.1] ?? "")
                return result == .orderedSame ? order(paths[ids.0] ?? "", paths[ids.1] ?? "") : result
            }
        // What has several other sides stands before all names, and after all codes.
        case .otherAccount:
            compare = { one, other in
                let names = [one, other].map { entry -> String? in if case .account(let id) = entry.other { paths[id] } else { nil } }
                if let first = names[0], let second = names[1] { return order(first, second) }
                return names[0] == names[1] ? .orderedSame : names[0] == nil ? .orderedAscending : .orderedDescending
            }
        case .otherAccountCode:
            compare = { one, other in
                let names = [one, other].map { entry -> Guid? in if case .account(let id) = entry.other { id } else { nil } }
                if let first = names[0], let second = names[1] {
                    let result = order(codes[first] ?? "", codes[second] ?? "")
                    return result == .orderedSame ? order(paths[first] ?? "", paths[second] ?? "") : result
                }
                return names[0] == names[1] ? .orderedSame : names[0] == nil ? .orderedDescending : .orderedAscending
            }
        case .date: compare = plain { sort.period == .none ? $0.day : Self.period(sort.period, $0.day).from }
        case .reconciledDay: compare = plain { $0.reconciled ?? "" }
        case .state: compare = plain { ["v": 0, "y": 1, "c": 2, "n": 3][$0.split.reconcileState] ?? 4 }
        case .amount: compare = { Self.compare($0.amount, $1.amount) }
        case .description: compare = texts { $0.transaction.description }
        case .number: compare = { Self.compare(number: $0.details.number, $1.details.number) }
        case .memo: compare = texts { $0.split.memo }
        case .notes: compare = texts { $0.details.notes }
        }
        let wanted: ComparisonResult = sort.isDescending ? .orderedDescending : .orderedAscending
        return entries.enumerated().sorted { one, other in
            let result = compare(one.element, other.element)
            return result == .orderedSame ? one.offset < other.offset : result == wanted
        }.map(\.element)
    }

    private func group(of entry: Entry, _ sort: LedgerOptions.Sort) -> LedgerLine.Group {
        switch sort.key {
        case .account, .accountCode: return .account(entry.split.accountGuid)
        case .otherAccount, .otherAccountCode:
            if case .account(let id) = entry.other { return .account(id) }
            return .split
        // GnuCash puts what was reconciled into the month of the transaction, not into that of the reconciling.
        case .date, .reconciledDay:
            let days = Self.period(sort.period, entry.day)
            return .period(sort.period, from: days.from, to: days.to)
        case .state: return .state(entry.split.reconcileState)
        case .description: return .text(entry.transaction.description)
        case .memo: return .text(entry.split.memo)
        case .notes: return .text(entry.details.notes)
        case .number: return .text(entry.details.number)
        case .none, .register, .amount: return .text("")
        }
    }

    func line(_ kind: LedgerLine.Kind, _ entry: Entry, _ signs: LedgerOptions.Signs) throws -> LedgerLine {
        var line = LedgerLine(kind)
        line.transaction = entry.transaction.guid
        (line.day, line.entered, line.number, line.description) = (entry.day, entry.details.entered, entry.details.number, entry.transaction.description)
        (line.memo, line.notes, line.state, line.reconciled) = (entry.split.memo, entry.details.notes, entry.split.reconcileState, entry.reconciled)
        (line.account, line.other, line.amount) = (entry.split.accountGuid, entry.other, entry.amount.normalized())
        line.shown = read(entry.amount, entry.split.accountGuid, signs)
        line.balance = read(entry.balance, entry.split.accountGuid, signs)
        return line
    }

    private func read(_ money: Money, _ account: Guid, _ signs: LedgerOptions.Signs) -> Money {
        (isTurned(account, signs) ? money.negated() : money).normalized()
    }

    private func isTurned(_ account: Guid, _ signs: LedgerOptions.Signs) -> Bool {
        guard let part = parts[account] else { return false }
        return switch signs {
        case .asInTheBook: false
        case .incomeAndExpenses: part == .income || part == .expenses
        case .creditAccounts: part.isCreditNormal
        }
    }

    /// The first and the last day of what a day is in. A week starts on Sunday.
    static func period(_ period: LedgerOptions.Period, _ day: String) -> (from: String, to: String) {
        let numbers = day.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return (day, day) }
        let (year, month) = (numbers[0], numbers[1])
        func days(_ first: Int, _ count: Int) -> (String, String) {
            let next = DateComponents(calendar: utc, year: year, month: first + count, day: 1).date ?? .distantPast
            return (text(DateComponents(calendar: utc, year: year, month: first, day: 1).date ?? .distantPast), text(next.addingTimeInterval(-86400)))
        }
        switch period {
        case .none, .day: return (day, day)
        case .week:
            guard let date = DateComponents(calendar: utc, year: year, month: month, day: numbers[2]).date else { return (day, day) }
            let start = date.addingTimeInterval(-86400 * Double(utc.component(.weekday, from: date) - 1))
            return (text(start), text(start.addingTimeInterval(6 * 86400)))
        case .month: return days(month, 1)
        case .quarter: return days((month - 1) / 3 * 3 + 1, 3)
        case .year: return days(1, 12)
        }
    }

    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    static func text(_ date: Date) -> String {
        let day = utc.dateComponents([.year, .month, .day], from: date)
        func padded(_ number: Int?, _ width: Int) -> String {
            let digits = String(number ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return [padded(day.year, 4), padded(day.month, 2), padded(day.day, 2)].joined(separator: "-")
    }
}

extension BookStore {
    /// The number, the notes and the day of entry of each transaction that has a side in one of these accounts. A ledger
    /// that shows the other sides needs them of all accounts, for the balances.
    public func transactionDetails(in accounts: Set<Guid>) throws -> [Guid: TransactionDetails] {
        guard let document else { throw BookStoreError.cannotOpen }
        var found: [Guid: TransactionDetails] = [:]
        for transaction in try transactions() where transaction.splits.contains(where: { accounts.contains($0.accountGuid) }) {
            found[transaction.guid] = document.details(of: transaction.guid)
        }
        return found
    }
}

extension StoredSplit {
    /// "2027-01-31", for one that is on a statement.
    public var reconciledDay: String? { reconcileState == "y" ? reconcileDate.map { ReportBook.localDay($0) } : nil }
}
