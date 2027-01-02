// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Whole entries out of a file, with all accounts that they touch: what Quicken and others write as QIF, GnuCash's own list of
/// transactions as CSV, and what a broker writes as OFX. A plain statement of one bank account is `StatementFile`.
public struct EntryFile: Sendable {
    public enum Kind: String, Sendable {
        case bank = "BANK", cash = "CASH", card = "CREDIT", asset = "ASSET", liability = "LIABILITY"
        case income = "INCOME", expense = "EXPENSE", equity = "EQUITY", stock = "STOCK", fund = "MUTUAL"
        /// The file does not say it.
        case unknown = ""

        var isCategory: Bool { self == .income || self == .expense }
        var isShares: Bool { self == .stock || self == .fund }
    }

    /// An account or a category, as the file calls it.
    public struct Place: Equatable, Sendable {
        /// "Auto:Fuel". Empty for what the file gives no category.
        public let name: String
        public var kind: Kind
        /// Its symbol and its name.
        var security: (code: String, name: String)?
        /// Something was moved to or from it, so it is no category.
        var isAccount = false
        /// Shares are in an account of their own, inside that of the broker.
        var inside: String?

        public static func == (one: Self, other: Self) -> Bool { one.name == other.name && one.kind == other.kind }
    }

    struct Side: Equatable, Sendable {
        var place: String
        /// Nil for shares that come with a split: then `ratio` says how many there are for each.
        var value: Money
        var count: Money?
        var ratio: Money?
        var memo = ""
        var state = "n"
    }

    struct Entry: Equatable, Sendable {
        var id: String?
        /// Of the bank or broker, to know it again.
        var reference = ""
        var isVoided = false
        var day: String
        var text: String
        var number = ""
        var notes = ""
        var currency: String?
        /// The first one is that of the account it was written in.
        var sides: [Side]
        /// What one share cost: the place of the shares and the price.
        var price: (place: String, value: Money)?
        /// Why it cannot be taken.
        var problem: String?

        static func == (one: Self, other: Self) -> Bool { one.day == other.day && one.text == other.text && one.sides == other.sides && one.problem == other.problem }
    }

    public internal(set) var places: [Place] = []
    var entries: [Entry] = []
    public internal(set) var hasUnclearDates = false

    /// How much a file holds that a plain statement would lose.
    public enum Need: Sendable {
        case no
        /// Categories or parts of an entry.
        case better
        /// Shares or several accounts: as a statement, its numbers would be wrong.
        case must
    }

    public static func need(_ data: Data, named name: String) -> Need {
        let text = StatementFile.text(of: data)
        switch detectImportSource(fileName: name, text: text) {
        case .qif:
            let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            let sections = lines.filter { $0.lowercased().hasPrefix("!type:") }.map { $0.lowercased() }
            let accounts = sections.count { ["!type:bank", "!type:cash", "!type:ccard", "!type:oth a", "!type:oth l"].contains($0) }
            if accounts > 1 || sections.contains(where: { $0.hasPrefix("!type:inv") || $0.hasPrefix("!type:port") }) { return .must }
            return lines.contains { $0.count > 1 && ($0.hasPrefix("L") || $0.hasPrefix("S")) } ? .better : .no
        case .ofx:
            return text.range(of: "<INVSTMTRS>", options: .caseInsensitive) == nil ? .no : .must
        case .csv:
            return isTransactionList(parseCsvTable(text)) ? .must : .no
        default: return .no
        }
    }

    init() {}

    public init(_ data: Data, named name: String, dayFirst: Bool, coins: Int64 = 100) throws {
        let text = StatementFile.text(of: data)
        switch detectImportSource(fileName: name, text: text) {
        case .qif:
            var reader = QifReader(named: name, coins: coins)
            try reader.read(text, dayFirst: dayFirst)
            self = reader.file
        case .ofx where text.range(of: "<INVSTMTRS>", options: .caseInsensitive) != nil:
            var reader = BrokerReader(coins: coins)
            try reader.read(text)
            self = reader.file
        case .csv where Self.isTransactionList(parseCsvTable(text)): try readList(parseCsvTable(text), dayFirst)
        default:
            throw ImportFormatError(say("There are no transactions in this file."))
        }
        guard !entries.isEmpty else { throw ImportFormatError(say("There are no transactions in this file.")) }
        dropTwins()
        // The bigger sum says whether a category that nobody explained is money in or out.
        for index in places.indices where places[index].kind == .unknown && !places[index].name.isEmpty && !isList {
            guard !places[index].isAccount else {
                places[index].kind = .asset
                continue
            }
            let sum = entries.flatMap(\.sides).filter { $0.place == places[index].name }.reduce(Int128(0)) { $0 + Int128($1.value.num) * 1_000_000 / Int128($1.value.denom) }
            places[index].kind = sum < 0 ? .income : .expense
        }
        // In the order of the days, so that a split of shares finds what was bought before.
        entries = entries.enumerated().sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }.map(\.element)
        let used = Set(entries.flatMap(\.sides).map(\.place))
        places = places.filter { used.contains($0.name) }
    }

    /// GnuCash's own: the names are whole, and nothing says what kind they are.
    var isList = false

    mutating func see(_ name: String, _ kind: Kind = .unknown, isAccount: Bool = false) {
        if let index = places.firstIndex(where: { $0.name == name }) {
            if places[index].kind == .unknown { places[index].kind = kind }
            if isAccount { places[index].isAccount = true }
        } else {
            places.append(Place(name: name, kind: kind, isAccount: isAccount))
        }
    }

    mutating func seeShares(_ code: String, _ name: String, isFund: Bool, in account: String) -> String {
        let place = account + ":" + (name.isEmpty ? code : name)
        if !places.contains(where: { $0.name == place }) {
            places.append(Place(name: place, kind: isFund ? .fund : .stock, security: (code.isEmpty ? name : code, name), inside: account))
        }
        return place
    }

    static func count(_ text: String) -> Money? { parseImportAmount(text, coins: 1_000_000) }

    static func times(_ one: Money, _ other: Money, coins: Int64) -> Money? {
        let top = Int128(one.num) * Int128(other.num) * Int128(coins), bottom = Int128(one.denom) * Int128(other.denom)
        let size = top.magnitude, whole = size / bottom.magnitude + (size % bottom.magnitude * 2 >= bottom.magnitude ? 1 : 0)
        guard let num = Int64(exactly: whole) else { return nil }
        return try? Money(num: top < 0 ? -num : num, denom: coins).normalized()
    }

    static func sum(_ values: [Money]) -> Money { values.reduce(.zero) { (try? Money.add($0, $1)) ?? $0 } }

    /// A transfer is written in both accounts, and counts once. The one with more parts stays.
    private mutating func dropTwins() {
        struct Leg: Hashable {
            let day: String, account: String, num: Int64, denom: Int64, other: String
        }
        let accounts = Set(places.filter { !$0.kind.isCategory }.map(\.name))
        func leg(_ day: String, _ account: String, _ value: Money, _ other: String) -> Leg {
            let value = value.normalized()
            return Leg(day: day, account: account, num: value.num, denom: value.denom, other: other)
        }
        /// What an entry says about accounts other than its own.
        func legs(_ entry: Entry) -> [Leg] {
            guard let own = entry.sides.first?.place else { return [] }
            return entry.sides.dropFirst().filter { accounts.contains($0.place) && $0.place != own && $0.count == nil && $0.ratio == nil }.map { leg(entry.day, $0.place, $0.value, own) }
        }
        var told: [Leg: [Int]] = [:], gone: Set<Int> = []
        for (index, entry) in entries.enumerated() where entry.problem == nil && !entry.sides.isEmpty {
            // This one as the other account would have told it.
            if entry.sides.count == 2, accounts.contains(entry.sides[1].place) {
                let mine = leg(entry.day, entry.sides[0].place, entry.sides[0].value, entry.sides[1].place)
                if let twin = told[mine]?.first {
                    told[mine]?.removeFirst()
                    // The state of a side stands in its own account.
                    if let side = entries[twin].sides.firstIndex(where: { $0.place == mine.account && $0.value.normalized() == entry.sides[0].value.normalized() }) {
                        entries[twin].sides[side].state = entry.sides[0].state
                    }
                    gone.insert(index)
                    continue
                }
            }
            for one in legs(entry) {
                if entry.sides.count > 2, let plain = entries.indices.prefix(index).first(where: { other in
                    let before = entries[other]
                    return !gone.contains(other) && before.day == one.day && before.sides.count == 2 && before.sides[0].place == one.account && before.sides[1].place == one.other
                        && before.sides[0].value.normalized() == entry.sides.first { $0.place == one.account }?.value.normalized()
                }) {
                    if let side = entries[index].sides.firstIndex(where: { $0.place == one.account }) { entries[index].sides[side].state = entries[plain].sides[0].state }
                    gone.insert(plain)
                    told = told.mapValues { $0.filter { $0 != plain } }
                } else {
                    told[one, default: []].append(index)
                }
            }
        }
        entries = entries.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
    }
}
