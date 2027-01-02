// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Reads all of a QIF file, as Quicken and others write it: several accounts, categories, parts, transfers and shares.
/// By the public description of the format. What a record means in an account with shares was compared with GnuCash 5.16.
struct QifReader {
    private struct Part { var category = "", memo = "", amount: Money? }

    private struct Record {
        var day = "", amount: Money?, payee = "", memo = "", name = "", category = "", state = "n"
        var parts: [Part] = []
        var security = "", price: Money?, count: Money?, fee: Money?, moved: Money?
        var type = "", symbol = "", isIncome = false, isEmpty = true
    }

    private static var opening: String { say("Opening Balances") }
    private static var fees: String { say("Commissions") }
    private static let plain: [String: EntryFile.Kind] = [
        "!type:bank": .bank, "!type:cash": .cash, "!type:ccard": .card, "!type:oth a": .asset, "!type:oth l": .liability, "!type:oth s": .liability,
    ]

    private(set) var file = EntryFile()
    private let coins: Int64
    private var section = "!type:bank", account: String, kind = EntryFile.Kind.unknown, isNamed = false
    private var securities: [String: (code: String, isFund: Bool)] = [:]
    private var isDayFirst = false

    init(named name: String, coins: Int64) {
        self.coins = coins
        let stem = name.split(separator: "/").last ?? ""
        account = stem.split(separator: ".").first.map(String.init) ?? ""
        if account.isEmpty { account = "QIF" }
    }

    private static func head(_ line: String) -> String { line.trimmingCharacters(in: .whitespaces).lowercased() }

    mutating func read(_ text: String, dayFirst: Bool) throws {
        let lines = text.split(whereSeparator: \.isNewline).map { String($0) }
        var dates: [String] = [], isEntries = true
        for line in lines {
            if line.hasPrefix("!") { isEntries = Self.isEntries(Self.head(line)) }
            if isEntries, line.hasPrefix("D"), StatementFile.numbers(String(line.dropFirst())) != nil { dates.append(String(line.dropFirst())) }
        }
        let found = try StatementFile.dayFirst(dates)
        (isDayFirst, file.hasUnclearDates) = (found ?? dayFirst, found == nil && !dates.isEmpty)

        var record = Record()
        for raw in lines {
            if raw.hasPrefix("!") {
                try close(&record)
                let head = Self.head(raw)
                if !head.hasPrefix("!option") && !head.hasPrefix("!clear") { section = head }
                continue
            }
            guard let letter = raw.first else { continue }
            let value = raw.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
            if letter == "^" {
                try close(&record)
                continue
            }
            record.isEmpty = false
            take(letter, value, into: &record)
        }
        // The last one often has no end.
        try close(&record)
    }

    private static func isEntries(_ section: String) -> Bool { plain[section] != nil || isShares(section) }
    private static func isShares(_ section: String) -> Bool { section.hasPrefix("!type:inv") || section.hasPrefix("!type:port") }

    private func take(_ letter: Character, _ value: String, into record: inout Record) {
        let isShares = Self.isShares(section)
        func last(_ change: (inout Part) -> Void) { if !record.parts.isEmpty { change(&record.parts[record.parts.count - 1]) } }
        switch letter {
        case "D": record.day = value
        // "U" is the same again in newer files.
        case "T" where Self.isEntries(section): record.amount = parseImportAmount(value, coins: coins) ?? record.amount
        case "U": record.amount = record.amount ?? parseImportAmount(value, coins: coins)
        case "T": record.type = value
        case "P": record.payee = value
        case "M": record.memo = value
        case "N": record.name = value
        case "C": record.state = value.isEmpty ? "n" : "XxRr".contains(value.first!) ? "y" : "c"
        case "L": record.category = value
        case "Y": record.security = value
        case "I" where isShares: record.price = EntryFile.count(value)
        case "I": record.isIncome = true
        case "Q": record.count = EntryFile.count(value)
        case "O": record.fee = parseImportAmount(value, coins: coins)
        case "$" where isShares: record.moved = parseImportAmount(value, coins: coins)
        case "S" where section == "!type:security": record.symbol = value
        case "S": record.parts.append(Part(category: value))
        case "E" where !isShares: last { $0.memo = value }
        case "$": last { $0.amount = parseImportAmount(value, coins: coins) }
        default: break
        }
    }

    private static func kind(_ type: String) -> EntryFile.Kind {
        switch type.lowercased() {
        case "bank": .bank
        case "cash": .cash
        case "ccard": .card
        case "oth l": .liability
        case "": .unknown
        default: .asset
        }
    }

    private mutating func close(_ record: inout Record) throws {
        defer { record = Record() }
        guard !record.isEmpty else { return }
        if let kind = Self.plain[section] {
            if !isNamed {
                // Files without names say it in their first record.
                if record.payee.lowercased() == "opening balance", let name = Self.transfer(record.category) { account = name }
                isNamed = true
            }
            file.see(account, kind)
            add(record)
        } else if Self.isShares(section) {
            isNamed = true
            file.see(account, .asset)
            addShares(record)
        } else if section == "!account", !record.name.isEmpty {
            (account, isNamed) = (record.name, true)
            file.see(account, Self.kind(record.type))
        } else if section == "!type:cat", !record.name.isEmpty {
            file.see(record.name, record.isIncome ? .income : .expense)
        } else if section == "!type:security", !record.name.isEmpty {
            securities[record.name] = (record.symbol, record.type.lowercased().contains("fund"))
        }
    }

    /// The account in "[Savings]" or "[Savings]/Class".
    private static func transfer(_ category: String) -> String? {
        guard category.hasPrefix("["), let end = category.firstIndex(of: "]") else { return nil }
        let name = category[category.index(after: category.startIndex)..<end].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Without the class behind a slash. Empty when there is none.
    private mutating func place(_ category: String, _ payee: String = "") -> String {
        if let name = transferred(category) {
            guard name != account else {
                file.see(Self.opening, .equity)
                return Self.opening
            }
            return name
        }
        let name = (category.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? "").split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: ":")
        file.see(name)
        return name
    }

    private mutating func transferred(_ category: String) -> String? {
        guard let name = Self.transfer(category) else { return nil }
        file.see(name, isAccount: true)
        return name
    }

    private func entry(_ record: Record, _ sides: [EntryFile.Side], _ problem: String? = nil) -> EntryFile.Entry {
        let day = StatementFile.date(record.day, dayFirst: isDayFirst), words = [record.payee, record.memo].filter { !$0.isEmpty }
        return .init(
            day: day ?? "", text: words.first ?? "", number: record.name, notes: words.count > 1 ? record.memo : "", sides: sides,
            problem: day == nil ? say("\"\(record.day)\" is not a date.") : problem)
    }

    private mutating func add(_ record: Record) {
        guard let amount = record.amount else { return file.entries.append(entry(record, [], say("That is not an amount."))) }
        var sides = [EntryFile.Side(place: account, value: amount, state: record.state)]
        if record.parts.isEmpty {
            sides.append(.init(place: place(record.category), value: amount.negated()))
        } else {
            for part in record.parts {
                guard let value = part.amount else { continue }
                sides.append(.init(place: place(part.category), value: value.negated(), memo: part.memo))
            }
            let rest = EntryFile.sum(sides.map(\.value))
            if rest.num != 0 { sides.append(.init(place: place(""), value: rest.negated())) }
        }
        guard amount.num != 0 || sides.contains(where: { $0.value.num != 0 }) else { return }
        file.entries.append(entry(record, sides))
    }

    // MARK: Shares

    private mutating func addShares(_ record: Record) {
        var record = record, action = record.name.lowercased()
        record.name = ""
        let isMoved = action.count > 3 && action.hasSuffix("x") && action != "stksplitx"
        if isMoved { action.removeLast() }
        // Where the money is: in the account itself, or in the one that is named.
        let money = Self.transfer(record.category).flatMap { isMoved ? transferred("[\($0)]") : nil } ?? account
        if record.payee.isEmpty { record.payee = [Self.word(action), record.security].filter { !$0.isEmpty }.joined(separator: " ") }

        let fee = record.fee ?? .zero, worth = record.price.flatMap { price in record.count.flatMap { EntryFile.times(price, $0, coins: coins) } }
        func category(_ usual: String, _ kind: EntryFile.Kind) -> String {
            let name = Self.transfer(record.category) == nil ? String(record.category.split(separator: "/").first ?? "") : ""
            file.see(name.isEmpty ? usual : name, kind)
            return name.isEmpty ? usual : name
        }
        func shares() -> String? {
            guard !record.security.isEmpty else { return nil }
            let known = securities[record.security]
            return file.seeShares(known?.code ?? "", record.security, isFund: known?.isFund ?? false, in: account)
        }
        func refuse(_ why: String) { file.entries.append(entry(record, [], why)) }
        func add(_ sides: [EntryFile.Side], price: String? = nil) {
            var new = entry(record, sides)
            if let price, let value = record.price, value.num > 0 { new.price = (price, value) }
            if !sides.isEmpty { new.sides[0].state = record.state }
            file.entries.append(new)
        }
        func plus(_ one: Money, _ other: Money) -> Money { (try? Money.add(one, other)) ?? one }
        let noShares = say("It does not say which shares it holds."), noCount = say("Enter how many shares."), noAmount = say("That is not an amount.")

        switch action {
        case "buy", "cvrshrt", "sell", "shtsell":
            guard let place = shares() else { return refuse(noShares) }
            guard let count = record.count, count.num > 0 else { return refuse(noCount) }
            let isBuy = action == "buy" || action == "cvrshrt"
            guard let total = record.amount ?? worth.map({ plus($0, isBuy ? fee : fee.negated()) }) else { return refuse(noAmount) }
            let cost = plus(total, isBuy ? fee.negated() : fee)
            var sides = [
                EntryFile.Side(place: money, value: isBuy ? total.negated() : total),
                .init(place: place, value: isBuy ? cost : cost.negated(), count: isBuy ? count : count.negated()),
            ]
            if fee.num != 0 {
                file.see(Self.fees, .expense)
                sides.append(.init(place: Self.fees, value: fee))
            }
            add(sides, price: place)
        case "reinvdiv", "reinvint", "reinvlg", "reinvsh", "reinvmd":
            guard let place = shares() else { return refuse(noShares) }
            guard let count = record.count, count.num > 0 else { return refuse(noCount) }
            guard let total = record.amount ?? worth else { return refuse(noAmount) }
            let cost = plus(total, fee.negated()), income = category(Self.income(action), .income)
            var sides = [EntryFile.Side(place: income, value: total.negated()), .init(place: place, value: cost, count: count)]
            if fee.num != 0 {
                file.see(Self.fees, .expense)
                sides.append(.init(place: Self.fees, value: fee))
            }
            add(sides, price: place)
        case "div", "intinc", "cgshort", "cglong", "cgmid", "miscinc":
            guard let total = record.amount ?? record.moved else { return refuse(noAmount) }
            add([.init(place: money, value: total), .init(place: category(Self.income(action), .income), value: total.negated())])
        case "miscexp", "margint":
            guard let total = record.amount ?? record.moved else { return refuse(noAmount) }
            add([.init(place: money, value: total.negated()), .init(place: category(action == "margint" ? say("Loan Interest") : say("Commissions"), .expense), value: total)])
        case "rtrncap":
            guard let place = shares() else { return refuse(noShares) }
            guard let total = record.amount ?? record.moved else { return refuse(noAmount) }
            add([.init(place: money, value: total), .init(place: place, value: total.negated(), count: .zero)])
        case "shrsin", "shrsout":
            guard let place = shares() else { return refuse(noShares) }
            guard let count = record.count, count.num > 0 else { return refuse(noCount) }
            file.see(Self.opening, .equity)
            let value = record.amount ?? worth ?? .zero, isIn = action == "shrsin"
            add([
                .init(place: Self.opening, value: isIn ? value.negated() : value),
                .init(place: place, value: isIn ? value : value.negated(), count: isIn ? count : count.negated()),
            ], price: place)
        case "stksplit":
            guard let place = shares() else { return refuse(noShares) }
            // New shares for ten old ones.
            guard let count = record.count, count.num > 0, let ratio = try? Money(num: count.num, denom: count.denom * 10) else { return refuse(noCount) }
            add([.init(place: place, value: .zero, ratio: ratio)])
        case "xin", "xout", "contrib", "withdrw", "cash", "":
            guard let total = record.amount ?? record.moved else { return refuse(noAmount) }
            let value = action == "xout" || action == "withdrw" ? Money(magnitudeOf: total).negated() : total
            add([.init(place: account, value: value), .init(place: place(record.category), value: value.negated())])
        case "reminder": return
        default: refuse(say("Saldima does not know what \"\(action)\" means."))
        }
    }

    private static func word(_ action: String) -> String {
        switch action {
        case "buy", "cvrshrt": say("Buy")
        case "sell", "shtsell": say("Sell")
        case "stksplit": say("Split", about: "shares")
        case "rtrncap": say("Return of capital")
        case "intinc", "reinvint": say("Interest")
        case "margint": say("Loan Interest")
        case "div", "reinvdiv": say("Dividend")
        default: ""
        }
    }

    private static func income(_ action: String) -> String {
        switch action {
        case "intinc", "reinvint": say("Interest")
        case "cgshort", "reinvsh", "cglong", "reinvlg", "cgmid", "reinvmd": say("Investment gains")
        default: say("Dividends")
        }
    }
}

private extension Money {
    init(magnitudeOf other: Money) { self = other.num < 0 ? other.negated() : other }
}
