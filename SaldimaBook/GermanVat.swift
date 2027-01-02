// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A field of the German advance return for value added tax (Umsatzsteuer-Voranmeldung, form USt 1 A). The numbers are those of the form for 2026,
/// which the one for 2027 keeps, and the words are German as on the form.
public struct VatField: Equatable, Hashable, Identifiable, Sendable {
    public enum Kind: Sendable {
        /// What was sold, without the tax.
        case sale
        /// What was bought, without the tax.
        case purchase
        /// Tax that is owed.
        case tax
        /// Tax that somebody else was paid, and that comes back.
        case input
        /// Only for information.
        case note
    }

    public let number: String
    public let section: String
    public let name: String
    public let kind: Kind
    /// In percent, when the form works the tax out.
    public let rate: Int64?
    /// Where the tax of this field stands.
    public let taxNumber: String?

    public var id: String { number }
    /// As GnuCash writes it into an account.
    public var code: String { "K" + number }
    public var isBase: Bool { kind == .sale || kind == .purchase }

    private static func make(_ section: String, _ kind: Kind, _ rows: [(String, String, Int64?, String?)]) -> [VatField] {
        rows.map { VatField(number: $0.0, section: section, name: $0.1, kind: kind, rate: $0.2, taxNumber: $0.3) }
    }

    /// In the order of the form.
    public static let all: [VatField] =
        make("A. Steuerpflichtige Umsätze", .sale, [
            ("81", "Umsätze zu 19 %", 19, nil), ("86", "Umsätze zu 7 %", 7, nil), ("87", "Umsätze zu 0 %", 0, nil), ("35", "Umsätze zu anderen Steuersätzen", nil, "36"),
            ("77", "Land- und Forstwirtschaft (§ 24): Lieferungen in die EU", nil, nil), ("76", "Land- und Forstwirtschaft (§ 24): andere Umsätze", nil, "80"),
        ])
        + make("B. Steuerfreie Umsätze", .sale, [
            ("41", "Innergemeinschaftliche Lieferungen an Abnehmer mit USt-IdNr.", nil, nil), ("44", "Neue Fahrzeuge an Abnehmer ohne USt-IdNr.", nil, nil),
            ("49", "Neue Fahrzeuge außerhalb eines Unternehmens", nil, nil), ("43", "Weitere steuerfreie Umsätze mit Vorsteuerabzug, z. B. Ausfuhr", nil, nil),
            ("48", "Steuerfreie Umsätze ohne Vorsteuerabzug", nil, nil),
        ])
        + make("C. Innergemeinschaftliche Erwerbe", .purchase, [
            ("91", "Steuerfreie Erwerbe", nil, nil), ("89", "Erwerbe zu 19 %", 19, nil), ("93", "Erwerbe zu 7 %", 7, nil), ("90", "Erwerbe zu 0 %", 0, nil),
            ("95", "Erwerbe zu anderen Steuersätzen", nil, "98"), ("94", "Neue Fahrzeuge von Lieferern ohne USt-IdNr.", 19, "96"),
        ])
        + make("D. Leistungsempfänger als Steuerschuldner (§ 13b)", .purchase, [
            ("46", "Sonstige Leistungen von Unternehmern in der EU", 19, "47"), ("73", "Umsätze, die unter das GrEStG fallen", 19, "74"), ("84", "Andere Leistungen (§ 13b Abs. 2)", 19, "85"),
        ])
        + make("E. Ergänzende Angaben zu Umsätzen", .note, [
            ("42", "Lieferungen des ersten Abnehmers bei Dreiecksgeschäften", nil, nil), ("60", "Umsätze, für die der Empfänger die Steuer schuldet", nil, nil),
            ("21", "Nicht steuerbare sonstige Leistungen in der EU", nil, nil), ("45", "Übrige nicht steuerbare Umsätze", nil, nil),
        ])
        + make("F. Abziehbare Vorsteuerbeträge", .input, [
            ("66", "Vorsteuer aus Rechnungen von anderen Unternehmern", nil, nil), ("61", "Vorsteuer aus innergemeinschaftlichen Erwerben", nil, nil), ("62", "Entstandene Einfuhrumsatzsteuer", nil, nil),
            ("67", "Vorsteuer aus Leistungen nach § 13b", nil, nil), ("63", "Vorsteuer nach allgemeinen Durchschnittssätzen", nil, nil),
            ("59", "Vorsteuer für neue Fahrzeuge außerhalb eines Unternehmens", nil, nil), ("64", "Berichtigung des Vorsteuerabzugs (§ 15a)", nil, nil),
        ])
        + make("G. Andere Steuerbeträge", .tax, [
            ("65", "Steuer infolge des Wechsels der Besteuerungsform", nil, nil), ("69", "Unrichtig oder unberechtigt ausgewiesene Steuerbeträge", nil, nil),
        ])
        + make("H. Vorauszahlung", .input, [("39", "Abzug der Sondervorauszahlung (nur im Dezember)", nil, nil)])
        + make("I. Minderungen (§ 17)", .note, [("50", "Minderung der Bemessungsgrundlage", nil, nil), ("37", "Minderung der abziehbaren Vorsteuer", nil, nil)])

    /// The tax that goes with a base, for rates that only the person knows.
    public static let taxes: [VatField] = all.compactMap { base in
        base.taxNumber.map { VatField(number: $0, section: base.section, name: "Steuer zu Kennzahl \(base.number)", kind: .tax, rate: nil, taxNumber: nil) }
    }

    public static func of(_ code: String) -> VatField? {
        guard code.hasPrefix("K") else { return nil }
        // Before 2007 the rate was another one, and GnuCash still has its number.
        let number = code == "K51" ? "81" : String(code.dropFirst())
        return (all + taxes).first { $0.number == number }
    }

    /// Whether an account of this kind can be on it.
    public func takes(_ type: String) -> Bool {
        switch kind {
        case .sale, .note: type == "INCOME" || kind == .note && type == "EXPENSE"
        case .purchase: type == "EXPENSE" || type == "ASSET"
        case .tax: type == "LIABILITY" || type == "ASSET"
        case .input: type == "ASSET" || type == "LIABILITY" || type == "EXPENSE"
        }
    }

    // MARK: Names

    /// What the name of an account says. Nil when it says nothing about the tax.
    public static func guess(_ name: String, _ type: String) -> VatField? {
        let text = name.lowercased(), isForeign = ["innergemein", "i.g.", "eu-", "ig erwerb", "ig. "].contains { text.contains($0) }, isTurned = text.contains("13b")
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        /// "7 %" is not the end of "17 %".
        func says(_ rate: String) -> Bool { text.contains(try! Regex("(^|[^0-9,.])\(rate)(,0+)? ?(%|v\\.? ?h|prozent|$)")) }
        let number: String? = switch type {
        case "INCOME":
            if has("kleinunternehmer", "privat", "zins", "skonto erhalten") { nil }
            else if isTurned { "60" } else if isForeign { has("leistung") ? "21" : "41" } else if has("ausfuhr", "export", "drittland") { "43" }
            else if has("steuerfrei", "umsatzsteuerfrei") { "48" } else if says("19") { "81" } else if says("7") { "86" } else if says("0") { "87" } else { nil }
        case "EXPENSE", "ASSET", "LIABILITY":
            if has("vorsteuer") { isTurned ? "67" : isForeign ? "61" : "66" } else if has("einfuhrumsatzsteuer", "einfuhr-umsatzsteuer") { "62" } else if has("sondervorauszahlung") || text.contains("1/11") { "39" }
            else if type != "EXPENSE" { nil } else if isTurned { isForeign ? "46" : "84" } else if isForeign, has("erwerb", "waren", "lieferung") { says("7") ? "93" : "89" } else { nil }
        default: nil
        }
        return number.flatMap { number in all.first { $0.number == number } }.flatMap { $0.takes(type) ? $0 : nil }
    }
}

/// What a book says for one month or quarter.
public struct GermanVat: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let field: VatField
        /// For a base in whole euros, as the form wants it.
        public let amount: Money
        /// Nil where the form has none.
        public let tax: Money?
        /// Nobody marked an account for it, so it was worked out with the usual rate.
        public let isWorkedOut: Bool
        public let accounts: [(account: Guid, amount: Money)]

        public static func == (one: Row, two: Row) -> Bool {
            one.field == two.field && one.amount == two.amount && one.tax == two.tax && one.isWorkedOut == two.isWorkedOut && one.accounts.map(\.account) == two.accounts.map(\.account) && one.accounts.map(\.amount) == two.accounts.map(\.amount)
        }
    }

    public let rows: [Row]
    /// What is owed, what comes back, and what is left to pay: field 83.
    public let tax: Money
    public let input: Money
    public let due: Money
    public let from: String
    public let to: String

    /// The month, or 41 to 44 for a quarter, as the tax office numbers them. Nil for any other time.
    public var period: Int? {
        guard from.prefix(4) == to.prefix(4), from.hasSuffix("-01"), let first = Int(from.dropFirst(5).prefix(2)), let last = Int(to.dropFirst(5).prefix(2)), let next = try? addDays(to, 1), next.hasSuffix("-01") else { return nil }
        if first == last { return first }
        return last == first + 2 && first % 3 == 1 ? 41 + first / 3 : nil
    }

    /// The file that GnuCash writes for the program Winston. Each field is there once, with its sum.
    public func xml() throws -> String? {
        guard let period, !rows.isEmpty else { return nil }
        var lines = ["<WinstonAusgang>", "  <Formular Typ=\"UST\"></Formular>", "  <Ordnungsnummer></Ordnungsnummer>", "  <AnmeldeJahr>\(from.prefix(4))</AnmeldeJahr>", "  <AnmeldeZeitraum>\(period)</AnmeldeZeitraum>"]
        for row in rows {
            let amount = row.field.isBase || row.field.kind == .note && row.field.number != "37" ? try row.amount.formatted(fraction: 1) : try row.amount.formatted(fraction: 100)
            lines.append("  <Kennzahl Nr=\"\(row.field.number)\">\(amount)</Kennzahl>")
            if let number = row.field.taxNumber, let tax = row.tax { lines.append("  <Kennzahl Nr=\"\(number)\">\(try tax.formatted(fraction: 100))</Kennzahl>") }
        }
        return (lines + ["</WinstonAusgang>"]).joined(separator: "\n") + "\n"
    }
}

extension ReportBook {
    /// Sums of the accounts that are marked with a field, in the book's own money.
    public func germanVat(_ marks: [Guid: TaxMark], types: [Guid: String], closing: Set<Guid>, from: String, to: String) throws -> GermanVat {
        let fields = marks.compactMapValues { VatField.of($0.code) }
        let isTax = Set(fields.filter { [.input, .tax].contains($0.value.kind) }.map(\.key))
        var sums: [Guid: Money] = [:]
        for entry in transactions where !entry.voided && !closing.contains(entry.guid) {
            let day = entry.date.prefix(10)
            guard day >= from, day <= to, entry.splits.contains(where: { fields[$0.accountGuid] != nil }) else { continue }
            // When the tax is paid or carried over, the accounts are emptied. That is no new tax.
            let isEmptied = entry.splits.allSatisfy { isTax.contains($0.accountGuid) || ["BANK", "CASH", "LIABILITY", "ASSET", "EQUITY"].contains(types[$0.accountGuid]) }
            for split in entry.splits {
                guard let field = fields[split.accountGuid], let type = types[split.accountGuid] else { continue }
                // Money that comes in is negative in GnuCash.
                let isOwed = field.kind == .sale || field.kind == .tax || field.kind == .note && type == "INCOME"
                let amount = isOwed ? split.value.negated() : split.value
                if isTax.contains(split.accountGuid), isEmptied, amount.num < 0 { continue }
                sums[split.accountGuid] = try Money.add(sums[split.accountGuid] ?? .zero, amount)
            }
        }
        func parts(_ number: String) -> [(account: Guid, amount: Money)] {
            fields.filter { $0.value.number == number }.compactMap { one in sums[one.key].map { (one.key, $0) } }.sorted { (places[$0.0] ?? 0) < (places[$1.0] ?? 0) }
        }
        func sum(_ parts: [(account: Guid, amount: Money)]) throws -> Money { try parts.reduce(.zero) { try Money.add($0, $1.amount) } }

        var rows: [GermanVat.Row] = [], tax = Money.zero, input = Money.zero
        for field in VatField.all {
            let own = parts(field.number), taxes = field.taxNumber.map(parts) ?? []
            guard own.contains(where: { $0.amount.num != 0 }) || taxes.contains(where: { $0.amount.num != 0 }) else { continue }
            var amount = try sum(own), owed: Money?, isWorkedOut = false
            // Cents of a base are left out.
            if field.isBase || field.kind == .note && field.number != "37" { amount = Money(whole: amount.num / amount.denom) }
            if !taxes.isEmpty {
                owed = try sum(taxes)
            } else if let rate = field.rate {
                owed = try Money(num: amount.num * rate, denom: 100).normalized()
                isWorkedOut = field.taxNumber != nil
            }
            switch field.kind {
            case .input: input = try Money.add(input, amount)
            case .tax: tax = try Money.add(tax, amount)
            default: tax = try Money.add(tax, owed ?? .zero)
            }
            rows.append(.init(field: field, amount: amount, tax: owed, isWorkedOut: isWorkedOut, accounts: own + taxes))
        }
        return .init(rows: rows, tax: tax, input: input, due: try Money.subtract(tax, input), from: from, to: to)
    }
}

private extension Money {
    init(whole: Int64) { self = (try? Money(num: whole, denom: 1)) ?? .zero }
}

extension BookStore {
    public func germanVat(from: String, to: String) throws -> GermanVat {
        guard let document else { throw BookStoreError.cannotOpen }
        let types = Dictionary(document.accounts().map { ($0.guid, $0.type) }) { one, _ in one }
        return try reportBook().germanVat(document.taxMarks(), types: types, closing: closingTransactions(), from: from, to: to)
    }
}
