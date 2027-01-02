// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// The part of OFX that brokers write, by the public description of version 2.2: what was bought and sold, and what was paid for it.
struct BrokerReader {
    private(set) var file = EntryFile()
    private let coins: Int64
    private var securities: [String: (code: String, name: String, isFund: Bool)] = [:]

    init(coins: Int64) { self.coins = coins }

    /// What is between a tag and its end. Aggregates always have one.
    private static func blocks(_ text: Substring, _ names: [String]) -> [(name: String, body: Substring)] {
        var found: [(String, Substring)] = [], rest = text
        while let open = rest.firstIndex(of: "<") {
            guard let close = rest[open...].firstIndex(of: ">") else { break }
            let name = rest[rest.index(after: open)..<close].uppercased(), after = rest.index(after: close)
            guard names.contains(name), let end = rest[after...].range(of: "</\(name)>", options: .caseInsensitive) else {
                rest = rest[after...]
                continue
            }
            found.append((name, rest[after..<end.lowerBound]))
            rest = rest[end.upperBound...]
        }
        return found
    }

    private static func block(_ text: Substring, _ name: String) -> Substring? { blocks(text, [name]).first?.body }

    private static func field(_ text: Substring, _ name: String) -> String {
        guard let open = text.range(of: "<\(name)>", options: .caseInsensitive) else { return "" }
        let value = text[open.upperBound...].prefix { $0 != "<" && !$0.isNewline }.trimmingCharacters(in: .whitespacesAndNewlines)
        return [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")].reduce(value) { $0.replacing($1.0, with: $1.1) }
    }

    private static let trades = [
        "BUYDEBT", "BUYMF", "BUYOPT", "BUYOTHER", "BUYSTOCK", "SELLDEBT", "SELLMF", "SELLOPT", "SELLOTHER", "SELLSTOCK", "REINVEST", "INCOME", "INVEXPENSE", "MARGININTEREST",
        "RETOFCAP", "SPLIT", "TRANSFER", "INVBANKTRAN", "CLOSUREOPT", "JRNLFUND", "JRNLSEC",
    ]

    mutating func read(_ text: String) throws {
        for (name, body) in Self.blocks(text[...], ["STOCKINFO", "MFINFO", "DEBTINFO", "OPTINFO", "OTHERINFO"]) {
            let id = Self.field(body, "UNIQUEID")
            if !id.isEmpty { securities[id] = (Self.field(body, "TICKER"), Self.field(body, "SECNAME"), name == "MFINFO") }
        }
        for (_, statement) in Self.blocks(text[...], ["INVSTMTRS"]) {
            let number = Self.block(statement, "INVACCTFROM").map { Self.field($0, "ACCTID") } ?? "", currency = Self.field(statement, "CURDEF").uppercased()
            let account = [say("Investments"), String(number.suffix(4))].filter { !$0.isEmpty }.joined(separator: " ")
            file.see(account, .asset)
            guard let list = Self.block(statement, "INVTRANLIST") else { continue }
            for (name, body) in Self.blocks(list, Self.trades) { add(name, body, account, currency.isEmpty ? nil : currency) }
        }
    }

    private mutating func add(_ kind: String, _ body: Substring, _ account: String, _ currency: String?) {
        func money(_ name: String) -> Money? { parseImportAmount(Self.field(body, name), coins: coins) }
        func count(_ name: String) -> Money? { EntryFile.count(Self.field(body, name)) }
        let dayText = ["DTTRADE", "DTPOSTED", "DTSETTLE"].lazy.map { Self.field(body, $0) }.first { !$0.isEmpty } ?? "", day = parseImportDate(dayText)
        let about = securities[Self.field(body, "UNIQUEID")], shareName = about.map { $0.name.isEmpty ? $0.code : $0.name } ?? Self.field(body, "UNIQUEID")
        let memo = Self.field(body, "MEMO"), id = Self.field(body, "FITID")
        func words(_ word: String) -> String { [word, shareName].filter { !$0.isEmpty }.joined(separator: " ") }

        func add(_ text: String, _ sides: [EntryFile.Side], price: String? = nil, problem: String? = nil) {
            var new = EntryFile.Entry(day: day ?? "", text: text, notes: text == memo ? "" : memo, currency: currency, sides: sides)
            new.reference = id
            new.problem = day == nil ? say("\"\(dayText)\" is not a date.") : problem
            if let price, let value = count("UNITPRICE"), value.num > 0 { new.price = (price, value) }
            file.entries.append(new)
        }
        func place() -> String? { shareName.isEmpty ? nil : file.seeShares(about?.code ?? "", shareName, isFund: about?.isFund ?? kind.hasSuffix("MF"), in: account) }
        func fees() -> Money { EntryFile.sum(["COMMISSION", "TAXES", "FEES", "LOAD"].compactMap { money($0) }.map { $0.num < 0 ? $0.negated() : $0 }) }
        func see(_ name: String, _ kind: EntryFile.Kind) -> String {
            file.see(name, kind)
            return name
        }
        let noShares = say("It does not say which shares it holds."), noCount = say("Enter how many shares."), noAmount = say("That is not an amount.")

        switch kind {
        case _ where kind.hasPrefix("BUY") || kind.hasPrefix("SELL"):
            let isBuy = kind.hasPrefix("BUY"), text = words(isBuy ? say("Buy") : say("Sell"))
            guard let shares = place() else { return add(text, [], problem: noShares) }
            guard let units = count("UNITS"), units.num != 0 else { return add(text, [], problem: noCount) }
            guard let total = money("TOTAL") else { return add(text, [], problem: noAmount) }
            // Some write the units of a sale without a sign, and some the total of a purchase.
            let size = units.num < 0 ? units.negated() : units, paid = total.num < 0 ? total.negated() : total, fee = fees()
            let worth = isBuy ? (try? Money.subtract(paid, fee)) ?? paid : (try? Money.add(paid, fee)) ?? paid
            var sides = [
                EntryFile.Side(place: account, value: isBuy ? paid.negated() : paid),
                .init(place: shares, value: isBuy ? worth : worth.negated(), count: isBuy ? size : size.negated()),
            ]
            if fee.num != 0 { sides.append(.init(place: see(say("Commissions"), .expense), value: fee)) }
            add(text, sides, price: shares)
        case "REINVEST":
            let text = words(say("Dividend"))
            guard let shares = place() else { return add(text, [], problem: noShares) }
            guard let units = count("UNITS"), units.num != 0 else { return add(text, [], problem: noCount) }
            guard let total = money("TOTAL") else { return add(text, [], problem: noAmount) }
            let paid = total.num < 0 ? total.negated() : total, fee = fees()
            var sides = [
                EntryFile.Side(place: income(), value: paid.negated()),
                .init(place: shares, value: (try? Money.subtract(paid, fee)) ?? paid, count: units.num < 0 ? units.negated() : units),
            ]
            if fee.num != 0 { sides.append(.init(place: see(say("Commissions"), .expense), value: fee)) }
            add(text, sides, price: shares)
        case "INCOME":
            let isInterest = Self.field(body, "INCOMETYPE").uppercased() == "INTEREST", text = words(isInterest ? say("Interest") : say("Dividend"))
            guard let total = money("TOTAL") else { return add(text, [], problem: noAmount) }
            add(text, [.init(place: account, value: total), .init(place: income(), value: total.negated())])
        case "RETOFCAP":
            let text = words(say("Return of capital"))
            guard let shares = place() else { return add(text, [], problem: noShares) }
            guard let total = money("TOTAL") else { return add(text, [], problem: noAmount) }
            add(text, [.init(place: account, value: total), .init(place: shares, value: total.negated(), count: .zero)])
        case "INVEXPENSE", "MARGININTEREST":
            guard let total = money("TOTAL") else { return add(memo, [], problem: noAmount) }
            let paid = total.num < 0 ? total : total.negated()
            add(memo.isEmpty ? say("Commissions") : memo, [.init(place: account, value: paid), .init(place: see(kind == "INVEXPENSE" ? say("Commissions") : say("Loan Interest"), .expense), value: paid.negated())])
        case "SPLIT":
            let text = words(say("Split", about: "shares"))
            guard let shares = place() else { return add(text, [], problem: noShares) }
            guard let old = count("OLDUNITS"), let new = count("NEWUNITS"), let more = try? Money.subtract(new, old), more.num != 0 else { return add(text, [], problem: noCount) }
            add(text, [.init(place: shares, value: .zero, count: more)])
        case "TRANSFER":
            guard let shares = place() else { return add(memo, [], problem: noShares) }
            guard let units = count("UNITS"), units.num != 0 else { return add(words(""), [], problem: noCount) }
            let isOut = Self.field(body, "TFERACTION").uppercased() == "OUT", size = units.num < 0 ? units.negated() : units
            // What they had cost, or else what they were worth then.
            let worth = (money("AVGCOSTBASIS") ?? count("UNITPRICE")).flatMap { EntryFile.times($0, size, coins: coins) } ?? .zero
            add(memo.isEmpty ? shareName : memo, [
                .init(place: see(say("Opening Balances"), .equity), value: isOut ? worth : worth.negated()),
                .init(place: shares, value: isOut ? worth.negated() : worth, count: isOut ? size.negated() : size),
            ])
        case "INVBANKTRAN":
            guard let amount = money("TRNAMT"), amount.num != 0 else { return add(Self.field(body, "NAME"), [], problem: noAmount) }
            add(Self.field(body, "NAME").isEmpty ? memo : Self.field(body, "NAME"), [.init(place: account, value: amount), .init(place: see("", .unknown), value: amount.negated())])
        default: add(memo.isEmpty ? shareName : memo, [], problem: say("Saldima does not know what \"\(kind)\" means."))
        }

        func income() -> String {
            switch Self.field(body, "INCOMETYPE").uppercased() {
            case "INTEREST": see(say("Interest"), .income)
            case "CGLONG", "CGSHORT": see(say("Investment gains"), .income)
            default: see(say("Dividends"), .income)
            }
        }
    }
}
