// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// The statements that banks in most of the world write: MT940 (and MT942) of SWIFT, and CAMT.052 to .054 of ISO 20022.
/// A file mostly holds many of them, one a day, for the same account.
struct BankStatements {
    var rows: [ImportRow] = []
    var warnings: [String] = []
    var opening: StatementFile.Balance?
    var closing: StatementFile.Balance?
    /// More than one is more than one book account.
    var accounts: Set<String> = []

    /// Whatever order the days come in.
    mutating func open(_ balance: StatementFile.Balance) { if opening.map({ balance.date < $0.date }) ?? true { opening = balance } }
    mutating func close(_ balance: StatementFile.Balance) { if closing.map({ balance.date >= $0.date }) ?? true { closing = balance } }

    func checked() throws -> BankStatements {
        guard accounts.count <= 1 else { throw ImportFormatError(say("This file holds several accounts. Download one account at a time.")) }
        guard !rows.isEmpty else { throw ImportFormatError(say("No transactions were found in this file.")) }
        return self
    }

    private mutating func leaveOut(_ number: Int, _ why: String) { warnings.append(say("transaction \(count: number): \(why)")) }

    // MARK: MT940

    static func isMt940(_ text: String) -> Bool {
        let lines = text.prefix(20_000).split(whereSeparator: \.isNewline)
        return lines.contains { $0.hasPrefix(":25:") || $0.hasPrefix(":20:") } && lines.contains { $0.hasPrefix(":61:") || $0.hasPrefix(":60F:") || $0.hasPrefix(":60M:") }
    }

    static func mt940(_ text: String, coins: Int64) throws -> BankStatements {
        var found = BankStatements(), fields: [(tag: String, lines: [String])] = []
        for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline).map(String.init) {
            if let (tag, rest) = tag(of: line) {
                fields.append((tag, [rest]))
            } else if line.hasPrefix("-"), line.trimmingCharacters(in: .whitespaces).count <= 2 {
                fields.append(("-", []))
            } else if !fields.isEmpty {
                fields[fields.count - 1].lines.append(line)
            }
        }
        var number = 0
        for (index, field) in fields.enumerated() {
            let first = field.lines.first ?? ""
            switch field.tag {
            case "25":
                found.accounts.insert(first.filter { !$0.isWhitespace }.uppercased())
            case "60F", "60M", "62F", "62M":
                guard let balance = balance(first, coins) else { continue }
                if field.tag.hasPrefix("60") { found.open(balance) } else { found.close(balance) }
            case "61":
                number += 1
                guard let entry = entry(first, coins) else {
                    found.leaveOut(number, say("skipped (invalid amount)"))
                    continue
                }
                let more = index + 1 < fields.count && fields[index + 1].tag == "86" ? fields[index + 1].lines : []
                let (payee, memo) = about(more)
                let own = field.lines.dropFirst().joined(separator: " ")
                found.rows.append(ImportRow(date: entry.date, amount: entry.amount, payee: payee, memo: memo.isEmpty && payee.isEmpty ? own : memo, reference: entry.reference))
            default: break
            }
        }
        return try found.checked()
    }

    private static func tag(of line: String) -> (String, String)? {
        guard line.first == ":", let end = line.dropFirst().firstIndex(of: ":") else { return nil }
        let tag = line[line.index(after: line.startIndex)..<end]
        guard (2...3).contains(tag.count), tag.prefix(2).allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return (String(tag), String(line[line.index(after: end)...]))
    }

    /// "C251230EUR1000,00"
    private static func balance(_ text: String, _ coins: Int64) -> StatementFile.Balance? {
        guard let sign = text.first, "CD".contains(sign), let date = day(text.dropFirst().prefix(6)), let amount = money(text.dropFirst(10), coins) else { return nil }
        return .init(date: date, amount: sign == "D" ? amount.negated() : amount)
    }

    /// "2512310102D300,5N020NONREF": the day that counts for interest, the day it was booked, D or C or either of them taken back,
    /// the last letter of the currency, the amount, and what the customer and the bank call it.
    private static func entry(_ text: String, _ coins: Int64) -> (date: String, amount: Money, reference: String)? {
        guard let value = day(text.prefix(6)) else { return nil }
        var rest = text.dropFirst(6), date = value
        if rest.prefix(4).count == 4, rest.prefix(4).allSatisfy({ $0.isASCII && $0.isNumber }) {
            date = booked(rest.prefix(4), near: value) ?? value
            rest = rest.dropFirst(4)
        }
        // "ED" and "EC" are only expected, and only in MT942.
        guard let mark = ["RC", "RD", "EC", "ED", "C", "D"].first(where: { rest.hasPrefix($0) }) else { return nil }
        rest = rest.dropFirst(mark.count)
        if rest.first?.isLetter == true { rest = rest.dropFirst() }
        let digits = rest.prefix { $0.isASCII && $0.isNumber || $0 == "," || $0 == "." }
        guard let amount = money(digits, coins) else { return nil }
        // Money that was credited and is taken back again leaves.
        let leaves = ["D", "ED", "RC"].contains(mark)
        let names = rest.dropFirst(digits.count + 4).components(separatedBy: "//"), own = names.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let reference = ["", "NONREF"].contains(own.uppercased()) ? (names.count > 1 ? names[1].trimmingCharacters(in: .whitespaces) : "") : own
        return (date, leaves ? amount.negated() : amount, reference)
    }

    private static func day(_ digits: Substring) -> String? {
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let year = Int(digits.prefix(2)) else { return nil }
        return parseImportDate("\(year >= 80 ? 1900 + year : 2000 + year)-\(digits.dropFirst(2).prefix(2))-\(digits.suffix(2))")
    }

    /// It has no year. In January, an entry may still be from December, or the other way round.
    private static func booked(_ digits: Substring, near day: String) -> String? {
        guard let year = Int(day.prefix(4)), let month = Int(digits.prefix(2)), let other = Int(day.dropFirst(5).prefix(2)) else { return nil }
        let shift = month - other > 6 ? -1 : other - month > 6 ? 1 : 0
        return parseImportDate("\(year + shift)-\(digits.prefix(2))-\(digits.suffix(2))")
    }

    /// "1250,", "300,5". The comma is always there and thousands are never marked.
    private static func money(_ text: Substring, _ coins: Int64) -> Money? {
        let parts = text.replacing(",", with: ".").split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = parts.first, !whole.isEmpty, parts.count <= 2, parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let rest = parts.count == 2 && !parts[1].isEmpty ? parts[1] : "0"
        return try? Money.parseHalfUp("\(whole).\(rest)", fraction: coins)
    }

    /// Who it was and what for. Every country fills this field in its own way.
    private static func about(_ lines: [String]) -> (payee: String, memo: String) {
        let whole = lines.joined()
        // "105?00TEXT?20...?32NAME", from Germany, Austria and Poland, with whichever sign after the three digits.
        if whole.count > 4, whole.prefix(3).allSatisfy(\.isNumber), let mark = whole.dropFirst(3).first, !mark.isNumber, !mark.isLetter, !mark.isWhitespace, whole.dropFirst(4).prefix(2).allSatisfy(\.isNumber) {
            var texts: [Substring] = [], names: [Substring] = [], kind = ""
            for part in whole.dropFirst(3).split(separator: mark) {
                guard let code = Int(part.prefix(2)) else { continue }
                switch code {
                case 0: kind = String(part.dropFirst(2))
                case 20...29, 60...63: texts.append(part.dropFirst(2))
                case 32, 33: names.append(part.dropFirst(2))
                default: break
                }
            }
            let memo = purpose(joined(texts))
            return (tidy(joined(names)), memo.isEmpty ? tidy(kind) : memo)
        }
        // "/NAME/BAKKERIJ/REMI/Brood", from the Netherlands and Belgium.
        if whole.hasPrefix("/") {
            let parts = slashed(whole)
            let name = parts["NAME"] ?? parts["CNTP"].map { $0.split(separator: "/", omittingEmptySubsequences: false).dropFirst(2).first.map(String.init) ?? "" } ?? ""
            let memo = parts["REMI"].map { $0.replacing("USTD//", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) } ?? ""
            if !name.isEmpty || !memo.isEmpty { return (tidy(name), tidy(memo)) }
        }
        return ("", tidy(lines.joined(separator: " ")))
    }

    /// Each piece holds 27 letters. A shorter one ends with a word.
    private static func joined(_ pieces: [Substring]) -> String {
        pieces.reduce(into: "") { text, piece in text += piece.count < 27 ? piece + " " : piece }
    }

    private static let codes = ["SVWZ+", "EREF+", "KREF+", "MREF+", "CRED+", "DEBT+", "COAM+", "OAMT+", "ABWA+", "ABWE+", "IBAN+", "BIC+"]
    private static func isCode(_ text: Substring) -> Bool { codes.contains { text.hasPrefix($0) } }

    /// What is behind "SVWZ+", up to the next of these. Without any it is all of it.
    private static func purpose(_ text: String) -> String {
        guard let start = text.range(of: "SVWZ+") else {
            // A list of numbers for machines says nothing.
            guard isCode(text[...]) else { return tidy(text) }
            return ""
        }
        let rest = text[start.upperBound...], end = codes.compactMap { rest.range(of: $0)?.lowerBound }.min() ?? rest.endIndex
        return tidy(String(rest[..<end]))
    }

    /// Names of up to four capitals between slashes, each followed by its text.
    private static func slashed(_ text: String) -> [String: String] {
        let known: Set<String> = ["TRCD", "BENM", "ORDP", "NAME", "REMI", "ISDT", "EREF", "MARF", "CSID", "CNTP", "TRTP", "IBAN", "BIC", "ADDR", "ID", "PREF", "RTRN", "PURP", "ULTB", "ULTD", "NRTX", "CTRY", "ACCW", "SVCL"]
        var found: [String: String] = [:], now: String?
        for part in text.split(separator: "/", omittingEmptySubsequences: false).map(String.init) {
            if known.contains(part) { now = part } else if let name = now, found[name] == nil { found[name] = part } else if let name = now { found[name]? += "/" + part }
        }
        return found
    }

    // MARK: CAMT

    static func isCamt(_ text: String) -> Bool {
        let head = text.prefix(4096)
        return ["BkToCstmrStmt", "BkToCstmrAcctRpt", "BkToCstmrDbtCdtNtfctn"].contains { head.contains($0) }
    }

    static func camt(_ text: String, coins: Int64) throws -> BankStatements {
        guard let root = try? parseXMLTree(Data(text.utf8), folding: false) else { throw ImportFormatError(say("This file could not be read.")) }
        var found = BankStatements(), number = 0, pending = 0
        func visit(_ node: XNode) {
            guard !["Stmt", "Rpt", "Ntfctn"].contains(node.local) else { return read(node) }
            node.children.forEach(visit)
        }
        func read(_ statement: XNode) {
            if let account = statement.at("Acct", "Id", "IBAN") ?? statement.at("Acct", "Id", "Othr", "Id") {
                // One account may be kept in several currencies.
                found.accounts.insert(word(account).uppercased() + (statement.at("Acct", "Ccy").map(word) ?? ""))
            }
            for one in statement.all("Bal") {
                let kind = one.at("Tp", "CdOrPrtry", "Cd").map(word)
                guard let day = day(one.at("Dt")), let amount = signed(one, coins) else { continue }
                if kind == "OPBD" || kind == "PRCD" { found.open(.init(date: day, amount: amount)) } else if kind == "CLBD" { found.close(.init(date: day, amount: amount)) }
            }
            for entry in statement.all("Ntry") {
                number += 1
                let state = (entry.at("Sts", "Cd") ?? entry.at("Sts")).map(word) ?? "BOOK"
                guard state == "BOOK" || state.isEmpty else {
                    pending += 1
                    continue
                }
                guard let day = day(entry.at("BookgDt")) ?? day(entry.at("ValDt")) else {
                    found.leaveOut(number, say("skipped (invalid date)"))
                    continue
                }
                guard let amount = signed(entry, coins) else {
                    found.leaveOut(number, say("skipped (invalid amount)"))
                    continue
                }
                let info = entry.at("AddtlNtryInf").map(word) ?? "", parts = entry.all("NtryDtls").flatMap { $0.all("TxDtls") }
                func row(_ amount: Money, _ part: XNode?) -> ImportRow {
                    let (payee, memo) = part.map { about($0, isPayment: amount.num < 0) } ?? ("", "")
                    let own = part?.at("Refs", "EndToEndId").map(word) ?? "", bank = entry.at("AcctSvcrRef").map(word) ?? ""
                    return ImportRow(date: day, amount: amount, payee: payee, memo: memo.isEmpty && payee.isEmpty ? info : memo, reference: ["", "NOTPROVIDED"].contains(own.uppercased()) ? bank : own)
                }
                // Several payments in one entry are told apart when they are together what it is.
                let amounts = parts.compactMap { part -> Money? in
                    guard let own = part.at("Amt") ?? part.at("AmtDtls", "TxAmt", "Amt"), let money = money(own, coins) else { return nil }
                    return (part.at("CdtDbtInd").map(word) ?? entry.at("CdtDbtInd").map(word)) == "DBIT" ? money.negated() : money
                }
                if parts.count > 1, amounts.count == parts.count, let sum = try? amounts.reduce(Money.zero, { try Money.add($0, $1) }), sum.normalized() == amount.normalized() {
                    found.rows += zip(amounts, parts).filter { $0.0.num != 0 }.map { row($0, $1) }
                } else {
                    found.rows.append(row(amount, parts.count == 1 ? parts[0] : nil))
                }
            }
        }
        visit(root)
        if pending > 0 { found.warnings.append(say("Only announced and not booked yet, so left out: \(count: pending).")) }
        return try found.checked()
    }

    private static func about(_ part: XNode, isPayment: Bool) -> (payee: String, memo: String) {
        func name(_ side: String) -> String { (part.at("RltdPties", side, "Nm") ?? part.at("RltdPties", side, "Pty", "Nm")).map(word) ?? "" }
        let payee = isPayment ? name("Cdtr") : name("Dbtr")
        let texts = part.all("RmtInf").flatMap { info in
            info.all("Ustrd").map(word) + info.all("Strd").compactMap { ($0.at("CdtrRefInf", "Ref") ?? $0.at("RfrdDocInf", "Nb")).map(word) }
        }
        return (payee, texts.isEmpty ? part.at("AddtlTxInf").map(word) ?? "" : texts.joined(separator: " "))
    }

    private static func signed(_ node: XNode, _ coins: Int64) -> Money? {
        guard let amount = node.at("Amt").flatMap({ money($0, coins) }) else { return nil }
        return node.at("CdtDbtInd").map(word) == "DBIT" ? amount.negated() : amount
    }

    private static func money(_ node: XNode, _ coins: Int64) -> Money? { money(word(node)[...], coins) }

    /// In "Dt", as a day or as a moment.
    private static func day(_ node: XNode?) -> String? {
        (node?.at("Dt") ?? node?.at("DtTm")).flatMap { parseImportDate(String(word($0).prefix(10))) }
    }

    private static func word(_ node: XNode) -> String { tidy(decodeXmlEntities(node.text)) }
    private static func tidy(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}

private extension XNode {
    func all(_ name: String) -> [XNode] { children.filter { $0.local == name } }
    func at(_ path: String...) -> XNode? { path.reduce(self as XNode?) { node, name in node?.children.first { $0.local == name } } }
}
