// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// The five kinds of account that a report tells apart.
public enum ReportPart: String, CaseIterable, Sendable {
    case assets, liabilities, equity, income, expenses

    public init?(accountType: String) {
        switch accountType {
        case "ASSET", "BANK", "CASH", "STOCK", "MUTUAL", "RECEIVABLE": self = .assets
        case "LIABILITY", "CREDIT", "PAYABLE": self = .liabilities
        case "EQUITY": self = .equity
        case "INCOME": self = .income
        case "EXPENSE": self = .expenses
        default: return nil
        }
    }

    /// What someone has or owes.
    public static func isMoney(_ accountType: String) -> Bool {
        let part = ReportPart(accountType: accountType)
        return part == .assets || part == .liabilities
    }

    /// A debt, a sale and capital are negative in the book, and read as positive.
    public var isCreditNormal: Bool { self != .assets && self != .expenses }

    /// As it reads, or back again.
    public func turned(_ money: Money) -> Money { natural(money) }

    func natural(_ money: Money) -> Money { isCreditNormal ? money.negated() : money }
}

/// Finds the entries that close or adjust a year by their description, as GnuCash's reports do.
public struct EntryPattern: Equatable, Sendable {
    public var text: String
    public var isCaseSensitive: Bool
    public var isRegularExpression: Bool

    public init(_ text: String, isCaseSensitive: Bool = false, isRegularExpression: Bool = false) {
        self.text = text
        self.isCaseSensitive = isCaseSensitive
        self.isRegularExpression = isRegularExpression
    }

    public static let closing = EntryPattern("Closing Entries"), adjusting = EntryPattern("Adjusting Entries")

    /// Nil when it is no regular expression.
    func matcher() -> ((String) -> Bool)? {
        guard !text.isEmpty else { return { _ in false } }
        if isRegularExpression {
            guard let found = try? Regex(text) else { return nil }
            let pattern = isCaseSensitive ? found : found.ignoresCase()
            return { $0.contains(pattern) }
        }
        let wanted = isCaseSensitive ? text : text.lowercased()
        return { (isCaseSensitive ? $0 : $0.lowercased()).contains(wanted) }
    }
}

/// What a report is made of: the accounts in GnuCash's order, and every transaction.
public struct ReportBook: Sendable {
    public struct Node: Sendable {
        public let id: Guid
        public let name: String
        public let code: String
        public let part: ReportPart
        let children: [Node]
    }

    let roots: [Node]
    let transactions: [StoredTransaction]
    /// Kept in something else than the book's currency. They are not counted yet.
    let foreign: Set<Guid>
    let parts: [Guid: ReportPart]
    /// What customers owe.
    let owing: Set<Guid>
    /// Banks, cash and cards.
    let holding: Set<Guid>
    /// The place of each account when nobody asks what it is in.
    let places: [Guid: Int]
    /// Marked by GnuCash as closing a year, whatever their description is.
    private let marked: Set<Guid>
    let units: ForeignUnits?
    /// Only some of the accounts, so the two sides need not be the same.
    let isPart: Bool

    public init(accounts: [Account], transactions: [StoredTransaction], foreign: Set<Guid> = [], closing: Set<Guid> = []) {
        self.init(accounts: accounts, transactions: transactions, foreign: foreign, closing: closing, units: nil)
    }

    init(accounts: [Account], transactions: [StoredTransaction], foreign: Set<Guid>, closing: Set<Guid>, units: ForeignUnits?) {
        marked = closing
        isPart = false
        self.units = units
        let types = ["STOCK", "MUTUAL", "CASH", "ASSET", "RECEIVABLE", "CREDIT", "LIABILITY", "PAYABLE", "INCOME", "EXPENSE", "EQUITY", "BANK"]
        var parts: [Guid: ReportPart] = [:], owing: Set<Guid> = [], holding: Set<Guid> = []
        // By code, then by type, then by name.
        func inOrder(_ accounts: [Account]) -> [(account: Account, rank: Int, name: String)] {
            accounts.map { (account: $0, rank: types.firstIndex(of: $0.accountType) ?? types.count, name: $0.name.lowercased()) }
                .sorted { ($0.account.code, $0.rank, $0.name, $0.account.name) < ($1.account.code, $1.rank, $1.name, $1.account.name) }
        }
        func nodes(_ accounts: [Account]) -> [Node] {
            inOrder(accounts)
                .compactMap { one in
                    guard let part = ReportPart(accountType: one.account.accountType) else { return nil }
                    parts[one.account.guid] = part
                    if one.account.accountType == "RECEIVABLE" { owing.insert(one.account.guid) }
                    if ["BANK", "CASH", "CREDIT"].contains(one.account.accountType) { holding.insert(one.account.guid) }
                    return Node(id: one.account.guid, name: one.account.name, code: one.account.code, part: part, children: nodes(one.account.children))
                }
        }
        roots = nodes(accounts)
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        places = Dictionary(inOrder(flat(accounts)).enumerated().map { ($0.element.account.guid, $0.offset) }, uniquingKeysWith: min)
        self.parts = parts
        self.owing = owing
        self.holding = holding
        self.transactions = transactions
        self.foreign = foreign
    }

    /// As if the others were not there. What is in one that is left out moves up to the next one that stays.
    public func only(_ chosen: Set<Guid>?) -> ReportBook { chosen.map { ReportBook(self, only: $0) } ?? self }

    private init(_ whole: ReportBook, only chosen: Set<Guid>) {
        func kept(_ nodes: [Node]) -> [Node] {
            nodes.flatMap { node in
                let children = kept(node.children)
                return chosen.contains(node.id) ? [Node(id: node.id, name: node.name, code: node.code, part: node.part, children: children)] : children
            }
        }
        (roots, transactions, foreign, places, marked, units, isPart) = (kept(whole.roots), whole.transactions, whole.foreign, whole.places, whole.marked, whole.units, true)
        parts = whole.parts.filter { chosen.contains($0.key) }
        (owing, holding) = (whole.owing.intersection(chosen), whole.holding.intersection(chosen))
    }

    /// Only what is kept in one unit, counted in it. Nil is the currency of the book.
    func kept(in unit: CommodityRef?) -> ReportBook { ReportBook(self, in: unit) }

    /// Everything that its accounts are kept in, first the currency of the book.
    var usedUnits: [CommodityRef?] {
        let used = Set(parts.keys.compactMap { units?.units[$0] })
        return [nil] + used.sorted { ($0.space == "CURRENCY" ? 0 : 1, $0.id) < ($1.space == "CURRENCY" ? 0 : 1, $1.id) }
    }

    private init(_ whole: ReportBook, in unit: CommodityRef?) {
        let units = whole.units
        transactions = whole.transactions.map { one in
            let splits = one.splits.compactMap { split -> StoredSplit? in
                guard units?.units[split.accountGuid] == unit else { return nil }
                guard unit != nil else { return split }
                return split.guid.flatMap { units?.amounts[$0] }.map { StoredSplit(accountGuid: split.accountGuid, value: $0, guid: split.guid) }
            }
            return StoredTransaction(guid: one.guid, date: one.date, description: one.description, splits: splits)
        }
        (roots, foreign, places, marked, isPart) = (whole.roots, [], whole.places, whole.marked, true)
        (parts, owing, holding, self.units) = (whole.parts, whole.owing, whole.holding, nil)
    }

    /// What other currencies and shares are worth more than they were booked for.
    func gains(_ balances: Balances, on day: String, _ source: PriceSource) throws -> Money {
        guard let units else { return .zero }
        guard isPart else {
            // GnuCash forgets that income and expenses can be in other units too, and then its two sides differ.
            let earnings = try Money.subtract(balances.sum(.income), balances.sum(.expenses))
            return try Money.subtract(Money.subtract(balances.sum(.assets), balances.sum(.liabilities)), Money.add(balances.sum(.equity), earnings))
        }
        // Of only some accounts, it is what the assets among them have gained.
        let rates = try units.rates(on: day, source, of: transactions)
        var booked: [CommodityRef: Money] = [:], worth = Money.zero
        for (account, amount) in balances.own where parts[account] == .assets && units.units[account] != nil { worth = try Money.add(worth, amount) }
        for transaction in transactions where transaction.date.prefix(10) <= day {
            let currency = units.currencies[transaction.guid] ?? units.base
            for split in transaction.splits where parts[split.accountGuid] == .assets && units.units[split.accountGuid] != nil {
                booked[currency] = try Money.add(booked[currency] ?? .zero, split.value)
            }
        }
        for (currency, amount) in booked {
            if currency == units.base { worth = try Money.subtract(worth, amount) } else if let rate = rates[currency] { worth = try Money.subtract(worth, rate.of(amount, coins: units.coins)) }
        }
        return worth
    }

    /// What one of each other unit is worth on that day, with up to six places. Nil when nothing says it.
    public func rates(on day: String, _ source: PriceSource) throws -> [(unit: String, isCurrency: Bool, worth: Money?)] {
        guard let units else { return [] }
        let rates = try units.rates(on: day, source, of: transactions), used = Set(parts.keys.compactMap { units.units[$0] })
        return try used.sorted { ($0.space == "CURRENCY" ? 0 : 1, $0.id) < ($1.space == "CURRENCY" ? 0 : 1, $1.id) }.map { unit in
            (unit.id, unit.space == "CURRENCY", try rates[unit]?.of(Money(num: 1, denom: 1), coins: 1_000_000))
        }
    }

    /// Whether anything happened by then in an account that is kept in something else, such as shares.
    public func leavesSomeOut(until day: String) -> Bool {
        !foreign.isEmpty && transactions.contains { $0.date.prefix(10) <= day && $0.splits.contains { foreign.contains($0.accountGuid) } }
    }

    /// An account's name with all that it is in, such as "Expenses:Auto:Gas".
    func paths(separator: String = ":") -> [Guid: String] {
        var paths: [Guid: String] = [:]
        func walk(_ node: Node, _ above: String) {
            let path = above.isEmpty ? node.name : above + separator + node.name
            paths[node.id] = path
            for child in node.children { walk(child, path) }
        }
        for root in roots { walk(root, "") }
        return paths
    }

    func codes() -> [Guid: String] {
        var codes: [Guid: String] = [:]
        func walk(_ node: Node) {
            codes[node.id] = node.code
            for child in node.children { walk(child) }
        }
        for root in roots { walk(root) }
        return codes
    }

    func isMarkedClosing(_ transaction: Guid) -> Bool { marked.contains(transaction) }

    /// These accounts and all in them.
    public func withChildren(_ chosen: Set<Guid>) -> Set<Guid> {
        var found: Set<Guid> = []
        func walk(_ node: Node, _ isIn: Bool) {
            let isIn = isIn || chosen.contains(node.id)
            if isIn { found.insert(node.id) }
            for child in node.children { walk(child, isIn) }
        }
        for root in roots { walk(root, false) }
        return found
    }

    /// What each account got from the transactions that count.
    func balances(where counts: (_ day: Substring, _ transaction: StoredTransaction) -> Bool) throws -> Balances {
        var own: [Guid: Money] = [:]
        for transaction in transactions where counts(transaction.date.prefix(10), transaction) {
            for split in transaction.splits where !foreign.contains(split.accountGuid) {
                own[split.accountGuid] = try Money.add(own[split.accountGuid] ?? .zero, split.value)
            }
        }
        return Balances(own: own, parts: parts)
    }

    /// And what accounts in other units are worth on that day. One without a price counts as nothing.
    func balances(
        worthOn day: String, _ source: PriceSource, where counts: (_ day: Substring, _ transaction: StoredTransaction) -> Bool
    ) throws -> Balances {
        let balances = try balances(where: counts)
        guard let units else { return balances }
        var own = balances.own
        var unpriced: Set<Guid> = []
        let rates = try units.rates(on: day, source, of: transactions)
        for (account, amount) in try foreignAmounts(units, where: counts) where amount.num != 0 {
            if let rate = units.units[account].flatMap({ rates[$0] }) { own[account] = try rate.of(amount, coins: units.coins) } else { unpriced.insert(account) }
        }
        return Balances(own: own, parts: parts, unpriced: unpriced)
    }

    private func foreignAmounts(_ units: ForeignUnits, where counts: (_ day: Substring, _ transaction: StoredTransaction) -> Bool) throws -> [Guid: Money] {
        var sums: [Guid: Money] = [:]
        for transaction in transactions where counts(transaction.date.prefix(10), transaction) {
            for split in transaction.splits {
                guard units.units[split.accountGuid] != nil, let amount = split.guid.flatMap({ units.amounts[$0] }) else { continue }
                sums[split.accountGuid] = try Money.add(sums[split.accountGuid] ?? .zero, amount)
            }
        }
        return sums
    }

    /// What is in an account that is kept in something else than the book's currency, up to that day.
    public func foreignAmounts(until day: String, from start: String = "", closing: EntryPattern? = nil) throws -> [Guid: (amount: Money, unit: String, isCurrency: Bool)] {
        guard let units else { return [:] }
        let isClosing = try closing.map(closes)
        return try foreignAmounts(units) { date, one in date <= day && date >= start && isClosing?(one) != true }.reduce(into: [:]) { found, one in
            guard let unit = units.units[one.key] else { return }
            found[one.key] = (parts[one.key]?.natural(one.value).normalized() ?? one.value, unit.id, unit.space == "CURRENCY")
        }
    }

    /// What amounts in other units are worth on that day, by account. One that nothing tells the price of is left out.
    public func worth(of amounts: [Guid: Money], on day: String, _ source: PriceSource = .nearest) throws -> [Guid: Money] {
        guard let units else { return [:] }
        let rates = try units.rates(on: day, source, of: transactions)
        return try amounts.reduce(into: [:]) { found, one in
            if let rate = units.units[one.key].flatMap({ rates[$0] }) { found[one.key] = try rate.of(one.value, coins: units.coins) }
        }
    }

    /// Every transaction, with what accounts in the book's currency got also where the entry is in another one.
    public var entries: [StoredTransaction] { transactions }

    /// It has accounts in other currencies, or shares.
    public var hasOtherUnits: Bool { units != nil }

    /// The amounts that are in other units, the way they read.
    public func held(_ changes: [Guid: Money]) -> [Guid: (amount: Money, unit: String, isCurrency: Bool)] {
        changes.reduce(into: [:]) { found, one in
            guard let unit = units?.units[one.key] else { return }
            found[one.key] = (parts[one.key]?.natural(one.value).normalized() ?? one.value, unit.id, unit.space == "CURRENCY")
        }
    }

    /// Whether one of these has no price that tells its worth.
    public func lacksPrices(of changes: [Guid: Money], on day: String) throws -> Bool {
        let units = LedgerUnits(units, transactions, .nearest, only: nil)
        return try changes.contains { try $0.value.num != 0 && units.foreign($0.key) != nil && units.worth($0.value, in: $0.key, on: day).num == 0 }
    }

    /// Whether something is in such an account by then that no price tells the worth of.
    public func lacksPrices(on day: String, _ source: PriceSource) throws -> Bool {
        guard let units else { return false }
        let rates = try units.rates(on: day, source, of: transactions)
        return try foreignAmounts(units) { date, _ in date <= day }.contains { account, amount in amount.num != 0 && (!isPart || parts[account] != nil) && units.units[account].flatMap { rates[$0] } == nil }
    }

    /// Tells the entries that close a year: by the mark or by the words.
    func closes(_ pattern: EntryPattern) throws -> (StoredTransaction) -> Bool {
        let matches = try finds(pattern)
        return { marked.contains($0.guid) || matches($0) }
    }

    func finds(_ pattern: EntryPattern) throws -> (StoredTransaction) -> Bool {
        guard let matches = pattern.matcher() else { throw ReportError.badPattern }
        return { matches($0.description) }
    }

    /// The amounts are in the currency of the book already.
    func balances(of own: [Guid: Money]) -> Balances { Balances(own: own, parts: parts) }

    struct Balances {
        let own: [Guid: Money]
        let parts: [Guid: ReportPart]
        /// Something is in them, but nothing says what it is worth.
        var unpriced: Set<Guid> = []

        subscript(_ id: Guid) -> Money { own[id] ?? .zero }

        /// All accounts of one kind, the way it reads.
        func sum(_ part: ReportPart) throws -> Money {
            part.natural(try own.filter { parts[$0.key] == part }.values.reduce(.zero, Money.add))
        }
    }
}

/// How the accounts are drawn. The words and the first choices are GnuCash's.
public struct AccountTableOptions: Equatable, Sendable {
    public enum Parents: String, CaseIterable, Sendable {
        /// Only what is in the account itself.
        case own
        /// With everything below it.
        case total
        case hidden
    }

    /// Nil for all.
    public var levels: Int? = 3
    /// What is deeper is drawn at the last level, and not added up there.
    public var isFlat = false
    public var parents = Parents.own
    /// "Total Auto", below the accounts in it.
    public var hasSubtotals = false
    public var showsUnused = true
    public var blanksZeros = false
    /// For accounts in other currencies, and for shares.
    public var prices = PriceSource.nearest

    public init() {}
}

/// One line. What a line means is told by its kind, so that the words can be anybody's.
public struct ReportLine: Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case heading(ReportPart)
        case account(Guid)
        case subtotal(Guid)
        case total(ReportPart)
        /// Income less expenses up to the day, which no closing entry has moved yet.
        case earnings
        /// What other currencies and shares are worth more than they were booked for.
        case gains
        case liabilitiesAndEquity
        /// Income less expenses of the period.
        case net
        /// The sums of the columns.
        case sums
        /// The sums again, once the profit or the loss is in.
        case balanced
        /// What belongs to the owners, before the first day and at the end of the last.
        case capitalBefore, capitalAfter
        case investments, withdrawals
        /// What the capital grew by.
        case growth
        case moneyIn, totalIn, moneyOut, totalOut, difference
        /// Of a budget: what there was before it, and what it adds.
        case before(ReportPart), planned(ReportPart)
        case earningsBefore, earningsPlanned
        /// Assets that the budget brings and gives no place.
        case unplaced
    }

    public let kind: Kind
    /// Of an account.
    public let name: String
    public let depth: Int
    /// One for each column. Nil for a blank.
    public let amounts: [Money?]

    init(_ kind: Kind, name: String = "", depth: Int = 0, _ amounts: Money?...) {
        self.init(kind, name: name, depth: depth, amounts: amounts)
    }

    init(_ kind: Kind, name: String = "", depth: Int = 0, amounts: [Money?]) {
        self.kind = kind
        self.name = name
        self.depth = depth
        self.amounts = amounts.map { $0?.normalized() }
    }
}
