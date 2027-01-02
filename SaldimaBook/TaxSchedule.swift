// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Every rule here was found by running GnuCash 5.16 on a made-up book, and is held by Fixtures/answers/tax-schedules.json.

/// Who files the American tax return, as the book says it.
public struct TaxFiler: Equatable, Sendable {
    public var name: String
    /// "F1040" for a person, "F1065", "F1120" and "F1120S" for businesses, "Other", or empty.
    public var kind: String

    public init(name: String = "", kind: String = "") { (self.name, self.kind) = (name, kind) }

    public static let person = "F1040"
    /// It files the form of a company, where also what it has and owes stands.
    public var isBusiness: Bool { ["F1065", "F1120", "F1120S"].contains(kind) }
    public var files: Bool { kind != "Other" }
}

/// Where an account goes on the return.
public struct TaxMark: Equatable, Sendable {
    /// Three or four digits, or empty when none was chosen.
    public var code: String
    /// Which one of several forms.
    public var copy: Int
    /// Who paid has the name of the account that this one is in.
    public var isFromParent: Bool

    public init(code: String, copy: Int = 1, isFromParent: Bool = false) { (self.code, self.copy, self.isFromParent) = (code, copy, isFromParent) }
}

/// The accounts of the return, form by form.
public struct TaxSchedule: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let transaction: Guid
        public let day: String
        public let number: String, description: String, notes: String, memo: String
        /// The accounts on the other side.
        public let others: [Guid]
        public let amount: Money
    }

    public struct Sheet: Equatable, Sendable {
        public let account: Guid
        public let rows: [Row]
        /// What was there before the first day, for an account whose balance stands on the form. The total is what is there on the last.
        public let before: Money?
        public let total: Money
    }

    public struct Payer: Equatable, Sendable {
        /// Nil for a line that names nobody.
        public let name: String?
        /// Its place among all that the line knows, also without money in this time.
        public let number: Int
        public let sheets: [Sheet]
        public let total: Money
    }

    public struct Line: Equatable, Sendable {
        public let code: String
        public let copy: Int
        public let payers: [Payer]
        public let total: Money
        /// Nil for what is on no form.
        public let known: TaxLine?
    }

    /// It is marked, but nothing says where it goes, or a line that does not fit it.
    public struct Trouble: Equatable, Sendable {
        public let account: Guid
        public let code: String
    }

    public let lines: [Line]
    public let troubles: [Trouble]
    let from: String, to: String
    let names: [Guid: String]
}

public struct TaxScheduleOptions: Equatable, Sendable {
    /// All of them if nil.
    public var accounts: Set<Guid>?
    /// Payments for estimated taxes count for the year that they are for: from March to the end of the next February.
    public var movesEstimates = true
    public var showsUnused = true
    /// Other currencies count at the price nearest to the last day, and not to that of the entry.
    public var countsAtEnd = false

    public init() {}
}

extension ReportBook {
    /// Those that a transaction touches.
    public var usedAccounts: Set<Guid> { transactions.reduce(into: []) { used, one in for split in one.splits { used.insert(split.accountGuid) } } }

    public func taxSchedule(
        _ marks: [Guid: TaxMark], for filer: TaxFiler, from: String, to: String, _ options: TaxScheduleOptions = .init(),
        details: [Guid: TransactionDetails] = [:], order: @escaping Order = { $0.localizedCompare($1) }
    ) throws -> TaxSchedule {
        struct Key: Hashable {
            let code: String
            let copy: Int
        }
        var places: [Guid: Int] = [:], names: [Guid: (own: String, parent: String)] = [:]
        func walk(_ nodes: [Node], in parent: String?) {
            for node in nodes {
                (places[node.id], names[node.id]) = (places.count, (node.name, parent ?? node.name))
                walk(node.children, in: node.name)
            }
        }
        walk(roots, in: nil)
        func known(_ code: String) -> TaxLine? { Int(code).flatMap { TaxLine.of($0, for: filer.kind) } }
        // What counts on the German form for sales tax has no place here.
        let marked = marks.filter { !$0.value.code.hasPrefix("K") && places[$0.key] != nil && options.accounts?.contains($0.key) ?? true }
            .sorted { places[$0.key, default: 0] < places[$1.key, default: 0] }
        guard filer.files else { return .init(lines: [], troubles: [], from: from, to: to, names: [:]) }

        var wanted: [Key: [Guid]] = [:], troubles: [TaxSchedule.Trouble] = []
        for (account, mark) in marked {
            if takes(account, mark, filer) {
                wanted[Key(code: mark.code, copy: mark.copy), default: []].append(account)
            } else {
                troubles.append(.init(account: account, code: mark.code))
            }
        }
        let accounts = Set(wanted.values.joined()), isClosing = try closes(.closing)
        // Of a whole year the payments for its estimated taxes are those that are due for it.
        let year = Int(from.prefix(4)) ?? 0
        let isYear = options.movesEstimates && from.hasSuffix("-01-01") && to == from.prefix(4) + "-12-31"
        let ordered = inRegisterOrder(transactions.filter { one in !one.voided && !isClosing(one) && one.splits.contains { accounts.contains($0.accountGuid) } }, details, order)
        // Other currencies count at the price nearest to the day of the entry, as GnuCash does when nothing else is chosen.
        let units = LedgerUnits(units, transactions, .nearest, only: nil)
        var rows: [Guid: [TaxSchedule.Row]] = [:], before: [Guid: Money] = [:]
        for one in ordered {
            let day = String(one.date.prefix(10))
            for split in one.splits where accounts.contains(split.accountGuid) {
                let code = marks[split.accountGuid]?.code ?? "", known = known(code), isMoved = isYear && known?.code == 521
                if known?.holds != nil, day < from {
                    let amount = (parts[split.accountGuid] ?? .assets).natural(try units.worth(units.own(split), in: split.accountGuid, on: options.countsAtEnd ? to : day))
                    before[split.accountGuid] = try Money.add(before[split.accountGuid] ?? .zero, amount).normalized()
                }
                guard isMoved ? day >= "\(year)-03-01" && day < "\(year + 1)-03-01" : day >= from && day <= to else { continue }
                var others: [Guid] = []
                for other in one.splits where other.guid != split.guid && !others.contains(other.accountGuid) { others.append(other.accountGuid) }
                // Where both go, expenses are less than nothing.
                let part = known.map { $0.takesIncome && $0.takesExpenses } == true ? .income : parts[split.accountGuid] ?? .income
                rows[split.accountGuid, default: []].append(.init(
                    transaction: one.guid, day: day, number: details[one.guid]?.number ?? "", description: one.description, notes: details[one.guid]?.notes ?? "",
                    memo: split.memo, others: others, amount: part.natural(try units.worth(units.own(split), in: split.accountGuid, on: options.countsAtEnd ? to : day)).normalized()))
            }
        }

        var lines: [TaxSchedule.Line] = []
        for (key, accounts) in wanted {
            let known = known(key.code), sheets = try accounts.compactMap { account -> TaxSchedule.Sheet? in
                let start = before[account], own = rows[account] ?? []
                guard !own.isEmpty || start.map({ $0.num != 0 }) == true else { return nil }
                return .init(account: account, rows: own, before: known?.holds == nil ? nil : start ?? .zero, total: try own.reduce(start ?? .zero) { try Money.add($0, $1.amount) }.normalized())
            }
            guard options.showsUnused || !sheets.isEmpty else { continue }
            var payers: [(name: String?, sheets: [TaxSchedule.Sheet])] = []
            if known?.takesPayer == true {
                func payer(_ account: Guid) -> String { (marks[account]?.isFromParent == true ? names[account]?.parent : names[account]?.own) ?? "" }
                payers = Set(accounts.map(payer)).sorted { order($0, $1) == .orderedAscending }.map { name in (name, sheets.filter { payer($0.account) == name }) }
            } else {
                payers = [(nil, sheets)]
            }
            let found = try payers.enumerated().filter { !$0.element.sheets.isEmpty }.map { index, payer in
                TaxSchedule.Payer(name: payer.name, number: known?.record == .payment ? 1 : index + 1, sheets: payer.sheets, total: try payer.sheets.reduce(Money.zero) { try Money.add($0, $1.total) }.normalized())
            }
            lines.append(.init(code: key.code, copy: key.copy, payers: found, total: try found.reduce(Money.zero) { try Money.add($0, $1.total) }.normalized(), known: known))
        }
        // Form by form, and each copy of a form by itself.
        func place(_ line: TaxSchedule.Line) -> (Int, Int, Int, String) {
            let code = Int(line.code) ?? 0, form = line.known.flatMap { known in TaxLine.lines(for: known.filer).firstIndex { $0.form == known.form } } ?? -1
            return (form, line.copy, TaxLine.places[code] ?? code, line.code)
        }
        return .init(lines: lines.sorted { place($0) < place($1) }, troubles: troubles, from: from, to: to, names: names.mapValues(\.own))
    }

    private func takes(_ account: Guid, _ mark: TaxMark, _ filer: TaxFiler) -> Bool {
        guard let part = parts[account], let code = Int(mark.code) else { return false }
        if code == TaxLine.reportOnly { return part == .income || part == .expenses }
        return TaxLine.of(code, for: filer.kind)?.takes(part) ?? false
    }
}

extension TaxSchedule {
    /// The sales of securities, which the file cannot tell without their days and costs.
    public var untold: [Line] { lines.filter { $0.known?.record == .sale && !$0.payers.isEmpty } }

    /// The file that programs for tax returns read, version 042. Money out is negative there. Nil when there is nothing to tell.
    public func txf(program: String, on today: String) throws -> String? {
        func date(_ day: String) -> String { "\(day.dropFirst(5).prefix(2))/\(day.suffix(2))/\(day.prefix(4))" }
        var records = [["V042", "A" + program, "D" + date(today)]]
        for line in lines {
            guard let known = line.known, known.record != .sale else { continue }
            for payer in line.payers {
                func money(_ amount: Money) throws -> String { "$" + (try (known.takesIncome || known.holds == .debts ? amount : try Money.subtract(.zero, amount)).formatted(fraction: 100)) }
                let start = ["N" + line.code, "C\(line.copy)", "L\(payer.number)"], name = payer.name.map(Self.plain) ?? ""
                for sheet in payer.sheets {
                    let account = Self.plain(names[sheet.account] ?? name)
                    if known.record == .payment {
                        // No day of the next year, or the payment would be taken for that one.
                        for row in sheet.rows { records.append(["TD"] + start + ["D" + date(min(row.day, to)), try money(row.amount), "P" + name, "X\(date(row.day)) \(account)"]) }
                    } else {
                        records.append(["TD"] + start + [try money(sheet.total), "X\(date(from)) \(account)"])
                    }
                }
                records.append(["TS"] + start + [try money(payer.total)] + (known.record == .named ? ["P" + name] : []))
            }
        }
        guard records.count > 1 else { return nil }
        return records.map { ($0 + ["^"]).joined(separator: "\r\n") }.joined(separator: "\r\n") + "\r\n"
    }

    /// The file has only the letters of English.
    private static func plain(_ text: String) -> String {
        let folded = text.folding(options: .diacriticInsensitive, locale: nil)
        return String(folded.unicodeScalars.map { $0.value >= 32 && $0.value < 127 ? Character($0) : "?" }.prefix(80))
    }
}

extension BookStore {
    public func taxFiler() throws -> TaxFiler {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.taxFiler()
    }

    public func setTaxFiler(_ filer: TaxFiler) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        document.setTaxFiler(filer)
        try save()
    }

    public func taxMarks() throws -> [Guid: TaxMark] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.taxMarks()
    }

    /// Nil takes the account off the return.
    public func setTaxMark(_ mark: TaxMark?, of account: Guid) throws { try setTaxMarks([account: mark]) }

    public func setTaxMarks(_ marks: [Guid: TaxMark?]) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        for (account, mark) in marks { document.setTaxMark(mark, of: account) }
        try save()
    }
}
