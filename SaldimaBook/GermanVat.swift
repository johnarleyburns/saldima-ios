// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A line of the German advance return for value added tax (form USt 1 A of 2026), which has a number, the "Kennzahl", for each amount.
/// The lines and numbers are those of the form that the Federal Ministry of Finance published on December 29, 2025. The form for 2027,
/// published on December 22, 2026, kept them.
public struct VatLine: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// What the tax is on, in whole euros. The rate is given where the form works the tax out.
        case base(rate: Int64?)
        /// Tax that is owed.
        case owed
        /// Tax that is taken off.
        case input
        /// Paid ahead at the start of the year.
        case prepaid
        /// Said once more for information.
        case note
    }

    /// The Kennzahl.
    public let id: Int
    /// On the form.
    public let row: Int
    public let section: Character
    public let kind: Kind
    /// In the words of the form, which is German.
    public let name: String
    /// The Kennzahl of the tax on the same row.
    public var tax: Int?

    /// What somebody bought counts as the base in these parts, and there it is a cost.
    var isBought: Bool { section == "C" || section == "D" }
    /// More of it is a credit in the book.
    var isCredit: Bool {
        switch kind {
        case .base: !isBought
        case .owed: true
        case .input, .prepaid: false
        case .note: id == 37
        }
    }
    /// A number on its own, which no account alone decides.
    public static let rest = 83

    public static let all: [VatLine] = [
        .init(id: 81, row: 13, section: "A", kind: .base(rate: 19), name: "Steuerpflichtige Ums\u{E4}tze zum Steuersatz von 19 %"),
        .init(id: 86, row: 14, section: "A", kind: .base(rate: 7), name: "Steuerpflichtige Ums\u{E4}tze zum Steuersatz von 7 %"),
        .init(id: 87, row: 15, section: "A", kind: .base(rate: 0), name: "Steuerpflichtige Ums\u{E4}tze zum Steuersatz von 0 %"),
        .init(id: 35, row: 16, section: "A", kind: .base(rate: nil), name: "Steuerpflichtige Ums\u{E4}tze zu anderen Steuers\u{E4}tzen", tax: 36),
        .init(id: 36, row: 16, section: "A", kind: .owed, name: "Steuer auf Ums\u{E4}tze zu anderen Steuers\u{E4}tzen"),
        .init(id: 77, row: 17, section: "A", kind: .base(rate: 0), name: "Lieferungen land- und forstwirtschaftlicher Betriebe an Abnehmer mit USt-IdNr."),
        .init(id: 76, row: 18, section: "A", kind: .base(rate: nil), name: "Ums\u{E4}tze, f\u{FC}r die eine Steuer nach \u{A7} 24 UStG zu entrichten ist", tax: 80),
        .init(id: 80, row: 18, section: "A", kind: .owed, name: "Steuer nach \u{A7} 24 UStG"),
        .init(id: 41, row: 19, section: "B", kind: .base(rate: 0), name: "Innergemeinschaftliche Lieferungen an Abnehmer mit USt-IdNr."),
        .init(id: 44, row: 20, section: "B", kind: .base(rate: 0), name: "Innergemeinschaftliche Lieferungen neuer Fahrzeuge an Abnehmer ohne USt-IdNr."),
        .init(id: 49, row: 21, section: "B", kind: .base(rate: 0), name: "Innergemeinschaftliche Lieferungen neuer Fahrzeuge au\u{DF}erhalb eines Unternehmens"),
        .init(id: 43, row: 22, section: "B", kind: .base(rate: 0), name: "Weitere steuerfreie Ums\u{E4}tze mit Vorsteuerabzug"),
        .init(id: 48, row: 23, section: "B", kind: .base(rate: 0), name: "Steuerfreie Ums\u{E4}tze ohne Vorsteuerabzug"),
        .init(id: 91, row: 24, section: "C", kind: .base(rate: 0), name: "Steuerfreie innergemeinschaftliche Erwerbe"),
        .init(id: 89, row: 25, section: "C", kind: .base(rate: 19), name: "Innergemeinschaftliche Erwerbe zum Steuersatz von 19 %"),
        .init(id: 93, row: 26, section: "C", kind: .base(rate: 7), name: "Innergemeinschaftliche Erwerbe zum Steuersatz von 7 %"),
        .init(id: 90, row: 27, section: "C", kind: .base(rate: 0), name: "Innergemeinschaftliche Erwerbe zum Steuersatz von 0 %"),
        .init(id: 95, row: 28, section: "C", kind: .base(rate: nil), name: "Innergemeinschaftliche Erwerbe zu anderen Steuers\u{E4}tzen", tax: 98),
        .init(id: 98, row: 28, section: "C", kind: .owed, name: "Steuer auf innergemeinschaftliche Erwerbe zu anderen Steuers\u{E4}tzen"),
        .init(id: 94, row: 29, section: "C", kind: .base(rate: nil), name: "Innergemeinschaftliche Erwerbe neuer Fahrzeuge", tax: 96),
        .init(id: 96, row: 29, section: "C", kind: .owed, name: "Steuer auf innergemeinschaftliche Erwerbe neuer Fahrzeuge"),
        .init(id: 46, row: 30, section: "D", kind: .base(rate: nil), name: "Sonstige Leistungen eines im \u{FC}brigen Gemeinschaftsgebiet ans\u{E4}ssigen Unternehmers", tax: 47),
        .init(id: 47, row: 30, section: "D", kind: .owed, name: "Steuer auf sonstige Leistungen aus dem \u{FC}brigen Gemeinschaftsgebiet"),
        .init(id: 73, row: 31, section: "D", kind: .base(rate: nil), name: "Ums\u{E4}tze, die unter das GrEStG fallen", tax: 74),
        .init(id: 74, row: 31, section: "D", kind: .owed, name: "Steuer auf Ums\u{E4}tze, die unter das GrEStG fallen"),
        .init(id: 84, row: 32, section: "D", kind: .base(rate: nil), name: "Andere Leistungen nach \u{A7} 13b UStG", tax: 85),
        .init(id: 85, row: 32, section: "D", kind: .owed, name: "Steuer auf andere Leistungen nach \u{A7} 13b UStG"),
        .init(id: 42, row: 33, section: "E", kind: .base(rate: 0), name: "Lieferungen des ersten Abnehmers bei innergemeinschaftlichen Dreiecksgesch\u{E4}ften"),
        .init(id: 60, row: 34, section: "E", kind: .base(rate: 0), name: "Ums\u{E4}tze, f\u{FC}r die der Leistungsempf\u{E4}nger die Steuer schuldet"),
        .init(id: 21, row: 35, section: "E", kind: .base(rate: 0), name: "Nicht steuerbare sonstige Leistungen gem\u{E4}\u{DF} \u{A7} 18b Satz 1 Nummer 2 UStG"),
        .init(id: 45, row: 36, section: "E", kind: .base(rate: 0), name: "\u{DC}brige nicht steuerbare Ums\u{E4}tze"),
        .init(id: 66, row: 38, section: "F", kind: .input, name: "Vorsteuerbetr\u{E4}ge aus Rechnungen von anderen Unternehmern"),
        .init(id: 61, row: 39, section: "F", kind: .input, name: "Vorsteuerbetr\u{E4}ge aus dem innergemeinschaftlichen Erwerb"),
        .init(id: 62, row: 40, section: "F", kind: .input, name: "Entstandene Einfuhrumsatzsteuer"),
        .init(id: 67, row: 41, section: "F", kind: .input, name: "Vorsteuerbetr\u{E4}ge aus Leistungen nach \u{A7} 13b UStG"),
        .init(id: 63, row: 42, section: "F", kind: .input, name: "Vorsteuerbetr\u{E4}ge nach allgemeinen Durchschnittss\u{E4}tzen"),
        .init(id: 59, row: 43, section: "F", kind: .input, name: "Vorsteuerabzug f\u{FC}r innergemeinschaftliche Lieferungen neuer Fahrzeuge"),
        .init(id: 64, row: 44, section: "F", kind: .input, name: "Berichtigung des Vorsteuerabzugs"),
        .init(id: 65, row: 46, section: "G", kind: .owed, name: "Steuer infolge des Wechsels der Besteuerungsform"),
        .init(id: 69, row: 47, section: "G", kind: .owed, name: "Unrichtig oder unberechtigt ausgewiesene Steuerbetr\u{E4}ge"),
        .init(id: 39, row: 49, section: "H", kind: .prepaid, name: "Abzug der festgesetzten Sondervorauszahlung f\u{FC}r Dauerfristverl\u{E4}ngerung"),
        .init(id: 50, row: 51, section: "I", kind: .note, name: "Minderung der Bemessungsgrundlage"),
        .init(id: 37, row: 52, section: "I", kind: .note, name: "Minderung der abziehbaren Vorsteuerbetr\u{E4}ge"),
    ]

    private static let known = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { one, _ in one })
    public static func of(_ number: Int) -> VatLine? { known[number] }

    /// What the form calls its sums, by their rows, and its columns.
    public static let sums = [
        37: "Umsatzsteuer", 45: "Verbleibender Betrag", 48: "Umsatzsteuer-Vorauszahlung/\u{DC}berschuss",
        50: "83  Verbleibende Umsatzsteuer-Vorauszahlung/Verbleibender \u{DC}berschuss",
    ]
    public static let rowWord = "Zeile", numberWord = "Kennzahl"

    public static let sections: [(letter: Character, name: String)] = [
        ("A", "Steuerpflichtige Lieferungen, sonstige Leistungen und unentgeltliche Wertabgaben"), ("B", "Steuerfreie Lieferungen, sonstige Leistungen und unentgeltliche Wertabgaben"),
        ("C", "Innergemeinschaftliche Erwerbe"), ("D", "Leistungsempf\u{E4}nger als Steuerschuldner (\u{A7} 13b UStG)"), ("E", "Erg\u{E4}nzende Angaben zu Ums\u{E4}tzen"),
        ("F", "Abziehbare Vorsteuerbetr\u{E4}ge"), ("G", "Andere Steuerbetr\u{E4}ge"), ("H", "Vorauszahlung/\u{DC}berschuss"), ("I", "Erg\u{E4}nzende Angaben zu Minderungen"),
    ]
}

/// The form for one month or quarter.
public struct VatReturn: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public let account: Guid
        /// To the cent, as the book has it.
        public let amount: Money
    }

    public struct Row: Equatable, Sendable {
        /// On the form.
        public let row: Int
        /// Nil for a sum.
        public let line: VatLine?
        /// In whole euros.
        public let base: Money?
        public let tax: Money?
        public let parts: [Part]
    }

    public let rows: [Row]
    /// Entries between tax accounts alone, such as those that clear them for the payment. They are no tax of this time.
    public let cleared: Int
    /// A base without the tax that belongs to it, which the form does not work out.
    public let incomplete: [Int]
    let from: String, to: String

    public func row(_ number: Int) -> Row? { rows.first { $0.line?.id == number || number == VatLine.rest && $0.row == 50 } }
}

extension ReportBook {
    /// `settling` are the accounts for what is owed to the tax office and the like.
    public func vatReturn(_ marks: [Guid: Int], settling: Set<Guid> = [], from: String, to: String, showsUnused: Bool = false) throws -> VatReturn {
        let units = LedgerUnits(units, transactions, .nearest, only: nil), isClosing = try closes(.closing)
        let taxes = Set(marks.filter { VatLine.of($0.value).map { if case .base = $0.kind { false } else { $0.kind != .note } } ?? false }.keys)
        var sums: [Guid: Money] = [:], cleared = 0
        for one in transactions where !one.voided && !isClosing(one) {
            let day = String(one.date.prefix(10))
            guard day >= from, day <= to, one.splits.contains(where: { marks[$0.accountGuid] != nil }) else { continue }
            // Between the tax accounts and the account for what is paid to the tax office.
            let isClearing = one.splits.count > 1 && one.splits.allSatisfy { split in
                taxes.contains(split.accountGuid) || marks[split.accountGuid] == nil && settling.contains(split.accountGuid)
            } && one.splits.contains { taxes.contains($0.accountGuid) }
            if isClearing {
                cleared += 1
                continue
            }
            for split in one.splits where marks[split.accountGuid] != nil {
                sums[split.accountGuid] = try Money.add(sums[split.accountGuid] ?? .zero, units.worth(units.own(split), in: split.accountGuid, on: day)).normalized()
            }
        }
        var amounts: [Int: (sum: Money, parts: [VatReturn.Part])] = [:]
        for (account, number) in marks.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            guard let line = VatLine.of(number), let sum = sums[account] else { continue }
            let amount = line.isCredit ? sum.negated() : sum, old = amounts[number] ?? (.zero, [])
            amounts[number] = (try Money.add(old.sum, amount).normalized(), old.parts + [.init(account: account, amount: amount)])
        }
        func cents(_ money: Money) throws -> Money {
            // Half a cent goes up, and no base is more exact than a cent in euros.
            let top = Int128(money.num) * 100, bottom = Int128(money.denom), whole = (top.magnitude * 2 + bottom.magnitude) / (bottom.magnitude * 2)
            guard let num = Int64(exactly: top < 0 ? -Int128(whole) : Int128(whole)) else { throw MoneyError.overflow }
            return try Money(num: num, denom: 100)
        }
        func euros(_ money: Money) throws -> Money { try Money(num: money.num / money.denom, denom: 1) }

        var rows: [VatReturn.Row] = [], incomplete: [Int] = [], owed = Money.zero, input = Money.zero, others = Money.zero, prepaid = Money.zero
        func sum(_ row: Int, _ tax: Money) { rows.append(.init(row: row, line: nil, base: nil, tax: tax, parts: [])) }
        for line in VatLine.all {
            if line.id == 66 { sum(37, owed) }
            if line.id == 65 { sum(45, try Money.subtract(owed, input)) }
            if line.id == 39 { sum(48, try Money.add(Money.subtract(owed, input), others)) }
            if line.id == 50 { sum(50, try Money.subtract(Money.add(Money.subtract(owed, input), others), prepaid)) }
            guard let found = amounts[line.id] else {
                if showsUnused { rows.append(.init(row: line.row, line: line, base: nil, tax: nil, parts: [])) }
                continue
            }
            var base: Money?, tax: Money?
            switch line.kind {
            case .base(let rate):
                let whole = try euros(found.sum)
                base = whole
                if let rate, rate > 0 {
                    let (num, isTooLarge) = whole.num.multipliedReportingOverflow(by: rate)
                    guard !isTooLarge else { throw MoneyError.overflow }
                    tax = try Money(num: num, denom: 100)
                }
                if let number = line.tax, whole.num != 0, amounts[number] == nil { incomplete.append(line.id) }
            default: tax = try cents(found.sum)
            }
            if let tax {
                switch line.section {
                case "F": input = try Money.add(input, tax)
                case "G": others = try Money.add(others, tax)
                case "H": prepaid = tax
                case "I": break
                default: owed = try Money.add(owed, tax)
                }
            }
            rows.append(.init(row: line.row, line: line, base: base, tax: tax, parts: found.parts))
        }
        return .init(rows: rows, cleared: cleared, incomplete: incomplete, from: from, to: to)
    }
}

extension VatReturn {
    /// 1 to 12 for a month and 41 to 44 for a quarter, as the tax office counts them. Nil for any other time.
    public var period: Int? {
        guard from.prefix(4) == to.prefix(4), from.hasSuffix("-01"), let first = Int(from.dropFirst(5).prefix(2)), let last = Int(to.dropFirst(5).prefix(2)), let year = Int(from.prefix(4)) else { return nil }
        let days = [31, year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400)) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard days.indices.contains(last - 1), Int(to.suffix(2)) == days[last - 1] else { return nil }
        if first == last { return first }
        return first % 3 == 1 && last == first + 2 ? 41 + first / 3 : nil
    }

    /// The file that desktop GnuCash makes for the program Winston, which hands it on to ELSTER: whole euros for a base, and cents for a tax.
    /// What was paid, and tax that is taken off, is less than nothing there. The form itself has it as more than nothing.
    public func xml() -> String? {
        guard let period else { return nil }
        let numbers = rows.compactMap { row -> String? in
            guard let line = row.line, line.kind != .note else { return nil }
            let value = row.base?.num ?? row.tax.map { $0.num * (100 / max($0.denom, 1)) } ?? 0
            return value == 0 ? nil : "  <Kennzahl Nr=\"\(line.id)\">\(line.isCredit ? value : -value)</Kennzahl>\n"
        }
        return "<WinstonAusgang>\n  <Formular Typ=\"UST\"></Formular>\n  <Ordnungsnummer></Ordnungsnummer>\n  <AnmeldeJahr>\(from.prefix(4))</AnmeldeJahr>\n  <AnmeldeZeitraum>\(period)</AnmeldeZeitraum>\n"
            + numbers.joined() + "</WinstonAusgang>\n"
    }
}

extension BookStore {
    /// By account, the Kennzahl that it counts for.
    public func vatMarks() throws -> [Guid: Int] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.vatMarks()
    }

    /// Nil takes the account off the form. It stands where GnuCash keeps it, which is also where the line of an American return stands.
    public func setVatMark(_ number: Int?, of account: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        document.setVatMark(number, of: account)
        try save()
    }
}
