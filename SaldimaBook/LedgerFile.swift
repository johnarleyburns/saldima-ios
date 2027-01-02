// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A file that knows more than a bank does: several accounts, categories, divided entries or shares.
/// Quicken's QIF, an OFX file of a broker, and the table of entries that GnuCash writes.
public struct LedgerFile: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case bank = "BANK", card = "CREDIT", cash = "CASH", asset = "ASSET", liability = "LIABILITY", income = "INCOME", expense = "EXPENSE", equity = "EQUITY", stock = "STOCK", mutual = "MUTUAL"

        public var isCategory: Bool { self == .income || self == .expense }
        public var isShares: Bool { self == .stock || self == .mutual }
    }

    /// An account or a category that the file names.
    public struct Place: Equatable, Sendable {
        /// With ":" between an account and the one inside it. Empty for money that nobody placed.
        public var path: String
        public var type: Kind?
        /// What it is kept in, when that is not the money of the book.
        public var security: Security?
        public var currency: String?

        public var isCategory: Bool { type?.isCategory ?? false }
    }

    public struct Side: Equatable, Sendable {
        /// The number of the place.
        public var place: Int
        /// What it gets, in the money of the entry.
        public var value: Money
        /// How many shares, or how much in its own money. Nil when that is the same.
        public var quantity: Money?
        public var memo = ""
        /// GnuCash's letter.
        public var state = "n"
    }

    public struct Entry: Equatable, Sendable {
        public var date: String
        public var text: String
        public var number = ""
        public var notes = ""
        public var currency: String?
        public var sides: [Side]
    }

    public internal(set) var places: [Place] = []
    public internal(set) var entries: [Entry] = []
    /// What was left out, and why.
    public internal(set) var warnings: [String] = []
    public internal(set) var hasUnclearDates = false
    /// The names begin at the top of the book.
    var isWholePaths = false
    /// In QIF, an account that the file does not name.
    public static let unnamed = "?"

    fileprivate init() {}

    /// Nil for a file that only has what a bank knows.
    public init?(_ data: Data, named name: String, dayFirst: Bool, coins: Int64 = 100) throws {
        let text = StatementFile.text(of: data)
        guard !text.contains("%PDF-") else { return nil }
        switch detectImportSource(fileName: name, text: text) {
        case .qif:
            guard QifLedger.isLedger(text) else { return nil }
            self = try QifLedger.read(text, dayFirst, coins)
        case .ofx:
            guard text.range(of: "<INVSTMTRS>", options: .caseInsensitive) != nil else { return nil }
            self = try OfxLedger.read(text, coins)
        default:
            let table = parseCsvTable(text)
            guard let columns = CsvLedger.columns(table.header) else { return nil }
            self = CsvLedger.read(table, columns)
        }
        guard !entries.isEmpty else { throw ImportFormatError(say("No transactions")) }
    }

    fileprivate mutating func place(_ path: String, _ type: LedgerFile.Kind?, security: Security? = nil, currency: String? = nil) -> Int {
        if let index = places.firstIndex(where: { $0.path == path }) {
            if places[index].type == nil { places[index].type = type }
            return index
        }
        places.append(.init(path: path, type: type, security: security, currency: currency))
        return places.count - 1
    }

    /// Money between two accounts of the same file stands in both.
    fileprivate mutating func dropMirrors(_ owners: [Int]) {
        struct Move: Hashable { let date: String, from: Int, to: Int, value: Money }
        var open: [Move: Int] = [:], kept: [Entry] = []
        for (entry, owner) in zip(entries, owners) {
            let others = entry.sides.filter { $0.place != owner }
            if others.count == 1, let other = others.first, !places[other.place].isCategory {
                // The other account told about it before.
                let mirror = Move(date: entry.date, from: other.place, to: owner, value: other.value.negated().normalized())
                if let count = open[mirror], count > 0 {
                    open[mirror] = count - 1
                    continue
                }
                open[Move(date: entry.date, from: owner, to: other.place, value: other.value.normalized()), default: 0] += 1
            } else {
                for other in others where !places[other.place].isCategory {
                    open[Move(date: entry.date, from: owner, to: other.place, value: other.value.normalized()), default: 0] += 1
                }
            }
            kept.append(entry)
        }
        entries = kept
    }
}

// MARK: Quicken

private enum QifLedger {
    private static func lines(_ text: String) -> [Substring] { text.replacing("\r\n", with: "\n").split(omittingEmptySubsequences: true) { $0 == "\n" || $0 == "\r" } }

    private static func kind(_ line: Substring) -> String? {
        guard line.first == "!" else { return nil }
        let words = line.dropFirst().lowercased().trimmingCharacters(in: .whitespaces)
        return words.hasPrefix("type:") ? String(words.dropFirst(5)).trimmingCharacters(in: .whitespaces) : words
    }

    static func isLedger(_ text: String) -> Bool {
        let all = lines(text), kinds = all.compactMap(kind)
        return kinds.contains { $0 == "account" || $0 == "invst" || $0 == "cat" }
            // A bank names no categories.
            || all.contains { ($0.first == "L" || $0.first == "S") && $0.dropFirst().contains { $0.isLetter } }
    }

    private struct Record {
        var fields: [Character: String] = [:]
        var splits: [(category: String, memo: String, amount: String)] = []

        subscript(_ letter: Character) -> String { fields[letter] ?? "" }
    }

    static func read(_ text: String, _ dayFirst: Bool, _ coins: Int64) throws -> LedgerFile {
        var file = LedgerFile(), section = "bank", isList = false, account: Int?, record = Record(), owners: [Int] = [], held: [Int: Money] = [:]
        var incomes: Set<String> = [], expenses: Set<String> = [], symbols: [String: String] = [:], funds: Set<String> = []
        let all = lines(text), dates = all.filter { $0.first == "D" && $0.dropFirst().contains(where: \.isNumber) }.map { String($0.dropFirst()) }
        let found = try StatementFile.dayFirst(dates), isDayFirst = found ?? dayFirst
        file.hasUnclearDates = found == nil && dates.contains { StatementFile.numbers($0) != nil }

        /// The names of the categories come before the entries, or not at all.
        func category(_ name: String, _ amount: Money) -> Int {
            // What stands behind "/" is a class, and has no place in GnuCash.
            let plain = name.split(separator: "/", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            guard !plain.isEmpty else { return file.place("", nil) }
            if plain.hasPrefix("["), plain.hasSuffix("]") { return file.place(String(plain.dropFirst().dropLast()), nil) }
            return file.place(plain, incomes.contains(plain) || !expenses.contains(plain) && amount.num < 0 ? .income : .expense)
        }

        func finish(_ number: Int) {
            defer { record = Record() }
            guard !record.fields.isEmpty || !record.splits.isEmpty else { return }
            switch section {
            case "account":
                guard !record["N"].isEmpty else { return }
                let index = file.place(record["N"], type(record["T"]))
                if !isList { account = index }
            case "cat":
                if record.fields["I"] != nil { incomes.insert(record["N"]) } else { expenses.insert(record["N"]) }
            case "security":
                symbols[record["N"]] = record["S"]
                if record["T"].lowercased().contains("fund") { funds.insert(record["N"]) }
            case "class", "memorized", "prices", "budget", "tag", "template": return
            default:
                let owner = account ?? file.place(LedgerFile.unnamed, type(section))
                if file.places[owner].type == nil { file.places[owner].type = type(section) }
                guard let date = StatementFile.date(record["D"], dayFirst: isDayFirst) else {
                    return file.warnings.append(say("record \(count: number): skipped (no valid date)"))
                }
                do {
                    let entry = section == "invst" ? try trade(owner, date) : try plain(owner, date)
                    guard let entry else { return file.warnings.append(say("record \(count: number): skipped (no valid amount)")) }
                    file.entries.append(entry)
                    owners.append(owner)
                } catch {
                    file.warnings.append(say("record \(count: number): skipped (no valid amount)"))
                }
            }
        }

        func state() -> String {
            switch record["C"].lowercased() {
            case "x", "r": "y"
            case "*", "c": "c"
            default: "n"
            }
        }

        func plain(_ owner: Int, _ date: String) throws -> LedgerFile.Entry? {
            guard let amount = parseImportAmount(record["T"].isEmpty ? record["U"] : record["T"], coins: coins), amount.num != 0 else { return nil }
            var sides = [LedgerFile.Side(place: owner, value: amount, state: state())], rest = amount.negated()
            for split in record.splits {
                guard let part = parseImportAmount(split.amount, coins: coins) else { continue }
                sides.append(.init(place: category(split.category, part.negated()), value: part.negated(), memo: split.memo))
                rest = try Money.add(rest, part)
            }
            // Quicken writes the first balance as money from the account itself.
            let isOpening = record["P"].lowercased() == "opening balance" || record["L"] == "[\(file.places[owner].path)]"
            if rest.num != 0 {
                let other = isOpening ? file.place(say("Opening Balances"), .equity) : category(record.splits.isEmpty ? record["L"] : "", rest)
                sides.append(.init(place: other, value: rest))
            }
            return .init(date: date, text: record["P"].isEmpty ? record["M"] : record["P"], number: record["N"], notes: record["P"].isEmpty ? "" : record["M"], sides: sides)
        }

        func trade(_ owner: Int, _ date: String) throws -> LedgerFile.Entry? {
            func number(_ text: String) -> Money? { try? Money.parseExact(text.replacing(",", with: "")) }
            let action = record["N"].lowercased().filter(\.isLetter), name = record["Y"], symbol = symbols[name].flatMap { $0.isEmpty ? nil : $0 } ?? name
            let isMoved = action.hasSuffix("x") && !["xin", "xout"].contains(action), word = isMoved ? String(action.dropLast()) : action
            let amount = parseImportAmount(record["T"].isEmpty ? record["U"] : record["T"], coins: coins), fee = parseImportAmount(record["O"], coins: coins) ?? .zero, count = number(record["Q"])
            let broker = file.places[owner].path
            // Where the money is: here, or in the account that it goes to or comes from.
            var money = owner
            if isMoved, record["L"].hasPrefix("[") { money = category(record["L"], .zero) }
            func shares() -> Int { file.place(broker + ":" + name, funds.contains(name) ? .mutual : .stock, security: Security(market: "QUICKEN", code: symbol, name: name, isFund: funds.contains(name))) }
            func add(_ count: Money, to place: Int) throws { held[place] = try Money.add(held[place] ?? .zero, count) }
            let text = record["P"].isEmpty ? [record["N"], name].filter { !$0.isEmpty }.joined(separator: " ") : record["P"]
            func made(_ sides: [LedgerFile.Side]) -> LedgerFile.Entry {
                .init(date: date, text: text, notes: record["M"], sides: sides.filter { $0.value.num != 0 || $0.quantity != nil })
            }
            func income(_ name: String) -> Int { file.place(name, .income) }
            let source: Int? = switch word {
            case "div", "reinvdiv": income(say("Dividends"))
            case "intinc", "reinvint": income(say("Interest"))
            case "cglong", "reinvlg", "cgmid", "reinvmd", "cgshort", "reinvsh": income(say("Capital gains"))
            default: nil
            }
            switch word {
            case "buy", "cvrshrt", "sell", "shtsell":
                guard !name.isEmpty, let amount, let count, count.num != 0 else { return nil }
                let isBuy = word == "buy" || word == "cvrshrt", place = shares()
                let moved = isBuy ? count : count.negated(), cost = isBuy ? try Money.subtract(amount, fee) : try Money.add(amount, fee).negated()
                try add(moved, to: place)
                return made([
                    .init(place: place, value: cost, quantity: moved), .init(place: file.place(say("Commissions"), .expense), value: fee),
                    .init(place: money, value: isBuy ? amount.negated() : amount, state: money == owner ? state() : "n"),
                ])
            case "reinvdiv", "reinvint", "reinvlg", "reinvsh", "reinvmd":
                guard !name.isEmpty, let amount, let count, count.num != 0, let source else { return nil }
                let place = shares()
                try add(count, to: place)
                return made([.init(place: place, value: try Money.subtract(amount, fee), quantity: count), .init(place: file.place(say("Commissions"), .expense), value: fee), .init(place: source, value: amount.negated())])
            case "div", "intinc", "cglong", "cgshort", "cgmid":
                guard let amount, amount.num != 0, let source else { return nil }
                return made([.init(place: money, value: amount), .init(place: source, value: amount.negated())])
            case "stksplit":
                // So many new ones for ten old ones.
                guard !name.isEmpty, let count, count.num > 0 else { return nil }
                let place = shares(), before = held[place] ?? .zero
                let more = try Money.subtract(Money.multiply(before, Money(num: count.num, denom: count.denom * 10)), before)
                guard more.num != 0 else { return nil }
                try add(more, to: place)
                return made([.init(place: place, value: .zero, quantity: more)])
            case "shrsin", "shrsout":
                guard !name.isEmpty, let count, count.num != 0 else { return nil }
                let place = shares(), isIn = word == "shrsin", value = try amount ?? number(record["I"]).map { try Money.multiply($0, count).rounded(toFraction: coins) } ?? .zero
                let moved = isIn ? count : count.negated(), worth = isIn ? value : value.negated()
                try add(moved, to: place)
                return made([.init(place: place, value: worth, quantity: moved), .init(place: file.place(say("Opening Balances"), .equity), value: worth.negated())])
            case "rtrncap":
                guard !name.isEmpty, let amount, amount.num != 0 else { return nil }
                return made([.init(place: money, value: amount), .init(place: shares(), value: amount.negated(), quantity: .zero)])
            case "miscexp", "margint":
                guard let amount, amount.num != 0 else { return nil }
                let other = word == "margint" ? file.place(say("Commissions"), .expense) : category(record["L"].hasPrefix("[") ? "" : record["L"], amount)
                return made([.init(place: money, value: amount.negated()), .init(place: other, value: amount)])
            case "miscinc", "xin", "xout", "cash", "contribx", "withdrwx", "":
                guard var amount, amount.num != 0 else { return nil }
                if word == "xout" || word == "withdrw" { amount = amount.negated() }
                return made([.init(place: owner, value: amount, state: state()), .init(place: category(record["L"], amount.negated()), value: amount.negated())])
            default: return nil
            }
        }

        var number = 1
        for line in all {
            if let new = kind(line) {
                if new.hasPrefix("option:autoswitch") { isList = true } else if new.hasPrefix("clear:autoswitch") { isList = false } else if !new.hasPrefix("option") && !new.hasPrefix("clear") {
                    section = new
                    // The list of all accounts ends where the first one of them begins.
                    if new != "account" && new != "cat" && new != "class" && new != "security" && new != "memorized" && new != "prices" { isList = false }
                }
                record = Record()
                continue
            }
            guard let letter = line.first else { continue }
            let value = line.dropFirst().trimmingCharacters(in: .whitespaces)
            switch letter {
            case "^":
                finish(number)
                number += 1
            case "S" where section != "security": record.splits.append((value, "", ""))
            case "E" where !record.splits.isEmpty: record.splits[record.splits.count - 1].memo = value
            case "$" where !record.splits.isEmpty: record.splits[record.splits.count - 1].amount = value
            default: if record.fields[letter] == nil { record.fields[letter] = value }
            }
        }
        finish(number)
        file.dropMirrors(owners)
        file.settle()
        return file
    }

    private static func type(_ word: String) -> LedgerFile.Kind? {
        switch word.lowercased() {
        case "bank": .bank
        case "ccard": .card
        case "cash": .cash
        case "oth a": .asset
        case "oth l": .liability
        case "invst", "port", "mutual", "401(k)/403(b)": .asset
        default: nil
        }
    }
}

extension LedgerFile {
    /// Only with what is used, and with a kind for what was only named as the other side.
    fileprivate mutating func settle() {
        let used = Set(entries.flatMap { $0.sides.map(\.place) }), order = places.indices.filter(used.contains), new = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        places = order.map { index in
            var place = places[index]
            if place.type == nil, !place.path.isEmpty { place.type = .bank }
            return place
        }
        for entry in entries.indices {
            for side in entries[entry].sides.indices { entries[entry].sides[side].place = new[entries[entry].sides[side].place] ?? 0 }
        }
    }
}

// MARK: Brokers

private enum OfxLedger {
    /// What stands between a tag and its end, each time that it comes.
    private static func blocks(_ text: String, _ tag: String) -> [String] {
        var found: [String] = [], rest = text[...]
        while let start = rest.range(of: "<\(tag)>", options: .caseInsensitive) {
            let end = rest.range(of: "</\(tag)>", options: .caseInsensitive, range: start.upperBound..<rest.endIndex)
            found.append(String(rest[start.upperBound..<(end?.lowerBound ?? rest.endIndex)]))
            rest = end.map { rest[$0.upperBound...] } ?? ""
        }
        return found
    }

    static func read(_ text: String, _ coins: Int64) throws -> LedgerFile {
        var file = LedgerFile(), names: [String: Security] = [:]
        for (tag, isFund) in [("STOCKINFO", false), ("MFINFO", true), ("OPTINFO", false), ("OTHERINFO", false), ("DEBTINFO", false)] {
            for block in blocks(text, tag) {
                let id = ofxField(block, "UNIQUEID"), ticker = ofxField(block, "TICKER"), name = ofxField(block, "SECNAME")
                guard !id.isEmpty else { continue }
                names[id] = Security(market: ticker.isEmpty ? ofxField(block, "UNIQUEIDTYPE") : isFund ? "FUND" : "STOCK", code: ticker.isEmpty ? id : ticker, name: name.isEmpty ? id : name, isFund: isFund)
            }
        }
        for statement in blocks(text, "INVSTMTRS") {
            let id = ofxField(statement, "ACCTID"), broker = id.count > 4 ? "\u{2026}" + id.suffix(4) : id, currency = ofxField(statement, "CURDEF")
            let owner = file.place(broker.isEmpty ? LedgerFile.unnamed : broker, .asset)
            func shares(_ block: String) -> Int? {
                let id = ofxField(block, "UNIQUEID")
                guard !id.isEmpty else { return nil }
                let security = names[id] ?? Security(market: ofxField(block, "UNIQUEIDTYPE"), code: id, name: id, isFund: false)
                return file.place(file.places[owner].path + ":" + security.name, security.isFund ? .mutual : .stock, security: security)
            }
            func number(_ block: String, _ name: String) -> Money? { try? Money.parseExact(ofxField(block, name).replacing(",", with: "")) }
            func money(_ block: String, _ name: String) -> Money? { parseImportAmount(ofxField(block, name), coins: coins) }
            func add(_ block: String, _ sides: [LedgerFile.Side], _ word: String) {
                guard let date = parseImportDate(ofxField(block, "DTTRADE")) else { return file.warnings.append("\(word): " + say("skipped (invalid date)")) }
                let memo = ofxField(block, "MEMO"), name = sides.compactMap { file.places[$0.place].security?.name }.first ?? ""
                file.entries.append(.init(
                    date: date, text: memo.isEmpty ? [word, name].filter { !$0.isEmpty }.joined(separator: " ") : memo, number: "", notes: "", currency: currency.isEmpty ? nil : currency,
                    sides: sides.filter { $0.value.num != 0 || $0.quantity != nil }))
            }
            func missing(_ word: String) { file.warnings.append("\(word): " + say("skipped (invalid amount)")) }
            let list = blocks(statement, "INVTRANLIST").joined()
            for (tags, word) in [(["BUYSTOCK", "BUYMF", "BUYOPT", "BUYOTHER", "BUYDEBT"], say("Buy")), (["SELLSTOCK", "SELLMF", "SELLOPT", "SELLOTHER", "SELLDEBT"], say("Sell"))] {
                for block in tags.flatMap({ blocks(list, $0) }) {
                    guard let place = shares(block), let units = number(block, "UNITS"), let total = money(block, "TOTAL"), units.num != 0 else {
                        missing(word)
                        continue
                    }
                    // The total has what the broker takes in it: a purchase is negative, a sale positive.
                    let fee = try ["COMMISSION", "FEES", "TAXES", "LOAD"].compactMap { money(block, $0) }.reduce(.zero) { try Money.add($0, $1.num < 0 ? $1.negated() : $1) }
                    add(block, [
                        .init(place: place, value: try Money.add(total, fee).negated(), quantity: units.normalized()), .init(place: file.place(say("Commissions"), .expense), value: fee), .init(place: owner, value: total),
                    ], word)
                }
            }
            func source(_ block: String) -> Int {
                switch ofxField(block, "INCOMETYPE").uppercased() {
                case "INTEREST": file.place(say("Interest"), .income)
                case "CGLONG", "CGSHORT": file.place(say("Capital gains"), .income)
                default: file.place(say("Dividends"), .income)
                }
            }
            for block in blocks(list, "INCOME") {
                guard let total = money(block, "TOTAL"), total.num != 0 else {
                    missing(say("Dividend"))
                    continue
                }
                add(block, [.init(place: owner, value: total), .init(place: source(block), value: total.negated())], say("Dividend"))
            }
            for block in blocks(list, "REINVEST") {
                guard let place = shares(block), let units = number(block, "UNITS"), let total = money(block, "TOTAL"), units.num != 0 else {
                    missing(say("Dividend"))
                    continue
                }
                let paid = total.num < 0 ? total.negated() : total
                add(block, [.init(place: place, value: paid, quantity: units.normalized()), .init(place: source(block), value: paid.negated())], say("Dividend"))
            }
            for block in blocks(list, "RETOFCAP") {
                guard let place = shares(block), let total = money(block, "TOTAL"), total.num != 0 else {
                    missing("RETOFCAP")
                    continue
                }
                add(block, [.init(place: owner, value: total), .init(place: place, value: total.negated(), quantity: .zero)], "")
            }
            for block in blocks(list, "SPLIT") {
                guard let place = shares(block), let old = number(block, "OLDUNITS"), let new = number(block, "NEWUNITS"), old != new else {
                    missing("SPLIT")
                    continue
                }
                add(block, [.init(place: place, value: .zero, quantity: try Money.subtract(new, old).normalized())], say("Split"))
            }
            for block in blocks(list, "TRANSFER") {
                guard let place = shares(block), let units = number(block, "UNITS"), units.num != 0 else {
                    missing("TRANSFER")
                    continue
                }
                let isOut = ofxField(block, "TFERACTION").uppercased() == "OUT" && units.num > 0, moved = isOut ? units.negated() : units
                let price = number(block, "AVGCOSTBASIS") ?? number(block, "UNITPRICE") ?? .zero, value = try Money.multiply(price, moved).rounded(toFraction: coins)
                add(block, [.init(place: place, value: value, quantity: moved.normalized()), .init(place: file.place(say("Opening Balances"), .equity), value: value.negated())], "")
            }
            for block in blocks(list, "INVEXPENSE") {
                guard let total = money(block, "TOTAL"), total.num != 0 else {
                    missing("INVEXPENSE")
                    continue
                }
                add(block, [.init(place: owner, value: total), .init(place: file.place(say("Commissions"), .expense), value: total.negated())], "")
            }
            let cash = blocks(list, "INVBANKTRAN").joined()
            if !cash.isEmpty, let result = try? parseOfx(cash, coins: coins) {
                for row in result.rows {
                    file.entries.append(.init(
                        date: row.date, text: row.payee.isEmpty ? row.memo : row.payee, notes: row.payee.isEmpty ? "" : row.memo, currency: currency.isEmpty ? nil : currency,
                        sides: [.init(place: owner, value: row.amount), .init(place: file.place("", nil), value: row.amount.negated())]))
                }
                file.warnings += result.warnings
            }
            // Anything else that moves shares must not be lost without a word.
            for tag in ["CLOSUREOPT", "JRNLSEC", "JRNLFUND", "MARGININTEREST"] { for _ in blocks(list, tag) { file.warnings.append(tag) } }
        }
        file.entries = file.entries.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
        file.settle()
        return file
    }
}

// MARK: GnuCash's table

private enum CsvLedger {
    static func columns(_ header: [String]) -> [String: Int]? {
        let names = header.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        var found: [String: Int] = [:]
        for (key, name) in [("date", "date"), ("id", "transaction id"), ("account", "full account name"), ("amount", "amount num."), ("value", "value num."), ("sym", "amount with sym")] {
            guard let place = names.firstIndex(of: name) else { return nil }
            found[key] = place
        }
        for (key, name) in [("number", "number"), ("text", "description"), ("notes", "notes"), ("money", "commodity/currency"), ("memo", "memo"), ("state", "reconcile"), ("void", "void reason")] {
            found[key] = names.firstIndex(of: name)
        }
        return found
    }

    static func read(_ table: CsvTable, _ columns: [String: Int]) -> LedgerFile {
        var file = LedgerFile(), id = "", rows: [[String]] = []
        func cell(_ row: [String], _ name: String) -> String {
            guard let place = columns[name], row.indices.contains(place) else { return "" }
            return Csv.plain(row[place].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        func finish() {
            defer { rows = [] }
            guard let first = rows.first else { return }
            guard let date = parseImportDate(cell(first, "date")) else { return file.warnings.append(say("\"\(cell(first, "date"))\" is not a date.")) }
            // "CURRENCY::USD"
            let currency = cell(first, "money").split(separator: ":").last.map(String.init)
            guard cell(first, "void").isEmpty else { return }
            var entry = LedgerFile.Entry(date: date, text: cell(first, "text"), number: cell(first, "number"), notes: cell(first, "notes"), currency: currency, sides: []), sum = Money.zero
            for row in rows {
                guard let value = InvoiceFile.number(cell(row, "value")), let amount = InvoiceFile.number(cell(row, "amount")), let whole = try? Money.add(sum, value) else {
                    return file.warnings.append("\(date) \(entry.text): " + say("skipped (invalid amount)"))
                }
                sum = whole
                let unit = cell(row, "sym").split(separator: " ").last.map(String.init) ?? "", isMoney = unit.count == 3 && Locale.commonISOCurrencyCodes.contains(unit)
                var place = file.place(cell(row, "account"), nil, currency: isMoney ? unit : nil)
                if !isMoney, !unit.isEmpty, unit.contains(where: \.isLetter), file.places[place].security == nil {
                    file.places[place].security = Security(market: "", code: unit, name: unit, isFund: false)
                    file.places[place].type = .stock
                }
                place = min(place, file.places.count - 1)
                let state = cell(row, "state").lowercased()
                entry.sides.append(.init(place: place, value: value, quantity: amount.normalized() == value.normalized() ? nil : amount, memo: cell(row, "memo"), state: ["c", "y"].contains(state) ? state : "n"))
            }
            guard sum.num == 0, entry.sides.count > 1 || entry.sides.first?.quantity != nil else {
                return file.warnings.append("\(date) \(entry.text): " + say("skipped (invalid amount)"))
            }
            file.entries.append(entry)
        }
        for row in table.rows where row.contains(where: { !$0.isEmpty }) {
            let new = cell(row, "id")
            if !new.isEmpty && new != id || !cell(row, "date").isEmpty && new.isEmpty {
                finish()
                id = new
            }
            rows.append(row)
        }
        finish()
        file.isWholePaths = true
        // Its name says what it is, and if not, somebody does.
        for index in file.places.indices where file.places[index].type == nil {
            let top = file.places[index].path.split(separator: ":").first.map { $0.lowercased() } ?? ""
            file.places[index].type = top.hasPrefix("income") ? .income : top.hasPrefix("expense") ? .expense : top.hasPrefix("liabilit") ? .liability : top.hasPrefix("equity") ? .equity : .asset
        }
        return file
    }
}
