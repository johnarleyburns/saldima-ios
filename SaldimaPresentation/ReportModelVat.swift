// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The German return for value added tax. Its lines have the words of the form, which is only in German.
extension ReportModel {
    /// For the program Winston.
    public var vatFile: String? { taxed?.file }

    static var vatColumns: [String] { [say("Base amount"), say("Tax")] }

    private static func title(of row: RunGermanVat.Row) -> String {
        if let number = row.number { return GermanVatModel.words(of: number) }
        switch row.row {
        case 37: return "Umsatzsteuer"
        case 45: return "Verbleibender Betrag"
        case 48: return "Umsatzsteuer-Vorauszahlung/\u{DC}berschuss"
        default: return "83  Verbleibende Umsatzsteuer-Vorauszahlung/Verbleibender \u{DC}berschuss"
        }
    }

    func vatRows(_ reply: RunGermanVat.Reply) -> [Row] {
        func text(_ amount: Amount?) -> String { amount.map { AmountText.text($0, currency: reply.currency) } ?? "" }
        var rows: [Row] = [], section: Character?
        for one in reply.rows {
            let line = one.number.flatMap(VatLine.of)
            if let line, line.section != section, let name = VatLine.sections.first(where: { $0.letter == line.section })?.name {
                section = line.section
                rows.append(Row(id: rows.count, title: "\(line.section). \(name)", depth: 0, amounts: [], account: nil, isHeading: true, isTotal: false))
            }
            var row = Row(id: rows.count, title: Self.title(of: one), depth: line == nil ? 0 : 1, amounts: [text(one.base), text(one.tax)], account: nil, isHeading: false, isTotal: line == nil)
            row.detail = "Zeile \(one.row)"
            rows.append(row)
            for part in one.accounts {
                let isBase = one.base != nil
                rows.append(Row(id: rows.count, title: part.name, depth: 2, amounts: isBase ? [text(part.amount), ""] : ["", text(part.amount)], account: part.id, isHeading: false, isTotal: false))
            }
        }
        return rows
    }

    func vatCsv(_ reply: RunGermanVat.Reply) -> String {
        var lines = [(["Zeile", "Kennzahl", say("Name")] + Self.vatColumns).map(Self.field)]
        for one in reply.rows {
            let words = one.number.flatMap(VatLine.of)?.name ?? Self.title(of: one)
            lines.append([String(one.row), one.number.map(String.init) ?? (one.row == 50 ? "83" : ""), Self.field(words), one.base?.rawValue ?? "", one.tax?.rawValue ?? ""])
        }
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    var vatCaveat: String? {
        guard let taxed else { return nil }
        var caveats: [String] = []
        if taxed.currency != "EUR" { caveats.append(say("The form is in euros, and your book is not.")) }
        if !taxed.incomplete.isEmpty { caveats.append(say("The tax on \(taxed.incomplete.map(String.init).joined(separator: ", ")) is missing. Put the account with that tax on its line, too.")) }
        if taxed.cleared > 0 { caveats.append(say("Entries that only move tax between its accounts are not counted: \(count: taxed.cleared)")) }
        return caveats.isEmpty ? nil : caveats.joined(separator: " ")
    }
}
