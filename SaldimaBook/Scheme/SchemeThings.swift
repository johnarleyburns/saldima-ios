// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// What a file holds in its hand: an account, a split, an entry. It can only ask them.
final class SchemeAccount: SchemeThing {
    let row: SchemeBook.Account
    fileprivate(set) weak var parent: SchemeAccount?
    fileprivate(set) var children: [SchemeAccount] = []
    /// The same in the order of the book, which nobody chose.
    fileprivate(set) var unsorted: [SchemeAccount] = []
    fileprivate(set) var splits: [SchemeSplit] = []

    init(_ row: SchemeBook.Account) { self.row = row }
    override var name: String { "Account \(row.name)" }

    enum Balance: Hashable { case all, cleared, reconciled, withoutClosing }
    private var known: [Balance: [Money]] = [:]

    /// After each split. Only added up when somebody asks.
    func balances(_ kind: Balance) -> [Money] {
        if let found = known[kind] { return found }
        var sum = Money.zero, all: [Money] = []
        all.reserveCapacity(splits.count)
        for split in splits {
            let counts = switch kind {
            case .all: true
            case .cleared: ["y", "c", "f"].contains(split.state)
            case .reconciled: ["y", "f"].contains(split.state)
            case .withoutClosing: !split.entry.row.isClosing
            }
            if counts { sum = (try? Money.add(sum, split.amount)) ?? sum }
            all.append(sum)
        }
        known[kind] = all
        return all
    }

    var isRoot: Bool { row.type == "ROOT" }
    /// Without the root.
    var path: [SchemeAccount] { isRoot ? [] : (parent?.path ?? []) + [self] }
    var fullName: String { path.map(\.row.name).joined(separator: SchemeDesk.separator) }
    /// Each before those inside it.
    var descendants: [SchemeAccount] { children.flatMap { [$0] + $0.descendants } }
    var unsortedDescendants: [SchemeAccount] { unsorted.flatMap { [$0] + $0.unsortedDescendants } }
}

final class SchemeSplit: SchemeThing {
    unowned let entry: SchemeEntry
    unowned let account: SchemeAccount
    private let place: Int32
    /// In its account.
    fileprivate(set) var number: Int32 = 0

    init(_ place: Int, _ entry: SchemeEntry, _ account: SchemeAccount) { (self.place, self.entry, self.account) = (Int32(place), entry, account) }
    override var name: String { "Split" }

    var row: XMLBookDocument.SplitRow { entry.row.splits[Int(place)] }
    /// Of the account, with this one.
    func balance(_ kind: SchemeAccount.Balance) -> SchemeValue { SchemeLibrary.value(account.balances(kind)[Int(number)]) }
    var amount: Money { row.quantity ?? row.value }
    var state: String { row.reconcileState }
    var guid: String { row.guid?.description ?? "" }
    var action: String { row.guid.flatMap { entry.rest.actions[$0] } ?? "" }
    var reconciledOn: Int { row.reconcileDate.flatMap(SchemeDates.time) ?? 0 }
    /// The only one on the other side.
    var other: SchemeSplit? { entry.splits.count == 2 ? entry.splits.first { $0 !== self } : nil }
}

final class SchemeEntry: SchemeThing {
    private let whole: SchemeBook.Transaction
    /// GnuCash counts from the day alone, whatever the time of the entry says.
    let posted: Int
    private(set) lazy var entered = whole.more.entered
    /// Few files ask for it, and there are many entries.
    private var known: Rest?
    fileprivate(set) var splits: [SchemeSplit] = []

    private final class Rest {
        let rest: SchemeBook.Rest
        init(_ rest: SchemeBook.Rest) { self.rest = rest }
    }

    init(_ entry: SchemeBook.Transaction) { (whole, posted) = (entry, SchemeDates.neutral(SchemeDates.time(entry.row.date) ?? 0)) }
    override var name: String { "Transaction" }
    var row: XMLBookDocument.TransactionRow { whole.row }
    var currency: CommodityRef? { whole.more.currency }

    var rest: SchemeBook.Rest {
        if let known { return known.rest }
        let found = whole.more.rest
        known = Rest(found)
        return found
    }
}

final class SchemeCommodity: SchemeThing {
    let ref: CommodityRef
    let fullName: String
    let number: String
    let fraction: Int
    let symbol: String

    init(_ ref: CommodityRef, fullName: String, number: String, fraction: Int, symbol: String) {
        (self.ref, self.fullName, self.number, self.fraction, self.symbol) = (ref, fullName, number, fraction, symbol)
    }

    override var name: String { "Commodity \(ref.id)" }
    var isCurrency: Bool { ref.space == "CURRENCY" }
    /// In front of an amount: a word is kept apart from the number.
    var mark: String { shown == ref.id ? shown + " " : shown }
    var shown: String { symbol.isEmpty ? Self.symbols[ref.id] ?? ref.id : symbol }

    /// What they are known by next to each other: a dollar alone is that of the United States.
    static let symbols = [
        "USD": "$", "EUR": "€", "GBP": "£", "JPY": "JP¥", "CNY": "CN¥", "CAD": "C$", "AUD": "$", "NZD": "NZ$", "CHF": "Fr.", "SEK": "kr", "NOK": "kr", "DKK": "kr",
    ]
}

final class SchemePrice: SchemeThing {
    let row: SchemeBook.Price
    init(_ row: SchemeBook.Price) { self.row = row }
    override var name: String { "Price" }
}

/// The book itself, its prices, its list of currencies.
final class SchemeSource: SchemeThing {
    private let title: String
    init(_ title: String) { self.title = title }
    override var name: String { title }
}

/// How amounts are written.
final class SchemePrintInfo: SchemeThing {
    let commodity: SchemeCommodity?
    let places: Int
    let showsSymbol: Bool
    init(_ commodity: SchemeCommodity?, _ places: Int, _ showsSymbol: Bool) { (self.commodity, self.places, self.showsSymbol) = (commodity, places, showsSymbol) }
    override var name: String { "print-info" }
}

/// The copy of the book, put together so that each thing knows the others.
final class SchemeDesk {
    static let separator = ":"
    /// In the order in which the program numbers them.
    static let types = ["BANK", "CASH", "ASSET", "CREDIT", "LIABILITY", "STOCK", "MUTUAL", "CURRENCY", "INCOME", "EXPENSE", "EQUITY", "RECEIVABLE", "PAYABLE", "ROOT", "TRADING"]

    let book: SchemeBook
    let locale: Locale
    let root: SchemeAccount
    let accounts: [Guid: SchemeAccount]
    let entries: [SchemeEntry]
    let splits: [SchemeSplit]
    let prices: [SchemePrice]
    let wholeBook = SchemeSource("Book"), pricesSource = SchemeSource("PriceDB"), commodities = SchemeSource("CommodityTable")
    private var known: [CommodityRef: SchemeCommodity] = [:]
    /// Customers, invoices and lots, put together when a file asks for the first of them.
    lazy var trade = SchemeTrade(self)

    init(_ book: SchemeBook, _ locale: Locale) throws {
        (self.book, self.locale) = (book, locale)
        let accounts = Dictionary(book.accounts.map { ($0.guid, SchemeAccount($0)) }) { first, _ in first }
        guard let root = accounts[book.root] else { throw BookStoreError.cannotOpen }
        self.root = root
        for row in book.accounts {
            guard let account = accounts[row.guid], account !== root else { continue }
            account.parent = row.parent.flatMap { accounts[$0] } ?? root
            account.parent?.children.append(account)
        }
        for account in accounts.values {
            account.unsorted = account.children
            account.children.sort { one, other in
                if one.row.code != other.row.code { return one.row.code < other.row.code }
                let ranks = (Self.rank(one.row.type), Self.rank(other.row.type))
                if ranks.0 != ranks.1 { return ranks.0 < ranks.1 }
                return one.row.name.compare(other.row.name, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) == .orderedAscending
            }
        }
        self.accounts = accounts
        // As in a register: by day, by number, by when they were entered.
        entries = book.transactions.map(SchemeEntry.init).sorted {
            if $0.posted != $1.posted { return $0.posted < $1.posted }
            if $0.row.isClosing != $1.row.isClosing { return !$0.row.isClosing }
            let numbers = ReportBook.compare(number: $0.row.number, $1.row.number)
            if numbers != .orderedSame { return numbers == .orderedAscending }
            if $0.entered != $1.entered { return $0.entered < $1.entered }
            return $0.row.description != $1.row.description ? $0.row.description < $1.row.description : $0.row.guid < $1.row.guid
        }
        for entry in entries {
            for (place, row) in entry.row.splits.enumerated() {
                guard let account = accounts[row.accountGuid] else { continue }
                let split = SchemeSplit(place, entry, account)
                entry.splits.append(split)
            }
            for split in entry.splits.count == 2 ? entry.splits : entry.splits.sorted(by: Self.precedes) {
                split.number = Int32(split.account.splits.count)
                split.account.splits.append(split)
            }
        }
        splits = entries.flatMap { $0.splits.sorted(by: Self.precedes) }
        prices = book.prices.map(SchemePrice.init).sorted { $0.row.time < $1.row.time }
        for one in book.securities {
            known[one.ref] = SchemeCommodity(one.ref, fullName: one.name, number: one.isin, fraction: Int(one.parts), symbol: one.symbol)
        }
    }

    /// Two of one entry in the same account.
    private static func precedes(_ one: SchemeSplit, _ other: SchemeSplit) -> Bool {
        if one.row.memo != other.row.memo { return one.row.memo < other.row.memo }
        if one.state != other.state { return one.state < other.state }
        let values = ReportBook.compare(one.row.value, other.row.value)
        return values == .orderedSame ? one.guid < other.guid : values == .orderedAscending
    }

    private static func rank(_ type: String) -> Int {
        ["STOCK", "MUTUAL", "CURRENCY", "CASH", "ASSET", "RECEIVABLE", "CREDIT", "LIABILITY", "PAYABLE", "INCOME", "EXPENSE", "EQUITY", "TRADING", "BANK"].firstIndex(of: type) ?? 99
    }

    func commodity(_ ref: CommodityRef) -> SchemeCommodity {
        if let one = known[ref] { return one }
        let one = SchemeCommodity(
            ref, fullName: ref.space == "CURRENCY" ? Self.name(of: ref.id) : ref.id, number: "",
            fraction: ref.space == "CURRENCY" ? Int(Money.coins(of: ref.id)) : 10_000, symbol: "")
        known[ref] = one
        return one
    }

    private static func name(of code: String) -> String { Locale(identifier: "en_US").localizedString(forCurrencyCode: code) ?? code }

    /// Nil when nothing of the kind is known.
    func find(_ space: String, _ id: String) -> SchemeCommodity? {
        let ref = CommodityRef(space: space == "ISO4217" ? "CURRENCY" : space, id: id)
        if let one = known[ref] { return one }
        guard ref.space == "CURRENCY", Locale.commonISOCurrencyCodes.contains(id) else { return nil }
        return commodity(ref)
    }

    func currency(of entry: SchemeEntry) -> SchemeCommodity { entry.currency.map(commodity) ?? currency }
    var currency: SchemeCommodity { commodity(CommodityRef(space: "CURRENCY", id: book.currency)) }
}
