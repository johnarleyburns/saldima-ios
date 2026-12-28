// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The American tax return, line by line.
extension ReportModel {
    /// The file for programs that make returns.
    public var txf: String? { filed?.txf }

    /// "Schedule C (2)" is the second one.
    private static func form(_ line: RunTaxReturn.Line) -> String {
        guard line.isKnown, let known = Int(line.code).flatMap(TaxLine.of) else { return line.code == "000" ? say("On no form") : say("Other lines") }
        return known.form + (line.copy > 1 ? " (\(line.copy))" : "")
    }

    static func title(ofTax code: String, isKnown: Bool = true) -> String {
        guard Int(code) != TaxLine.reportOnly else { return say("Only in this report") }
        return (isKnown ? Int(code).flatMap(TaxLine.of)?.name : nil) ?? say("Line \(code)")
    }

    var taxCaveat: String? {
        guard let filed else { return nil }
        var caveats: [String] = []
        if !filed.unplaced.isEmpty { caveats.append(say("No line of the return fits these accounts: \(filed.unplaced.joined(separator: ", ")).")) }
        if !filed.untold.isEmpty { caveats.append(say("Sales of shares are not in the TXF file. Enter them in the tax program.")) }
        return caveats.isEmpty ? nil : caveats.joined(separator: " ")
    }

    func taxRows(_ reply: RunTaxReturn.Reply) -> [Row] {
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        var rows: [Row] = [], form = ""
        func add(_ title: String, _ amount: Amount?, depth: Int = 0, account: Guid? = nil, heading: Bool = false, total: Bool = false, detail: String = "") {
            var row = Row(id: rows.count, title: title, depth: depth, amounts: [amount.map(text) ?? ""], account: account, isHeading: heading, isTotal: total)
            row.detail = detail
            rows.append(row)
        }
        for line in reply.lines {
            if Self.form(line) != form {
                form = Self.form(line)
                add(form, nil, heading: true)
            }
            add(Self.title(ofTax: line.code, isKnown: line.isKnown), line.total, total: true, detail: line.isKnown ? "TXF " + line.code : "")
            for payer in line.payers {
                // One account that has the payer's own name says it already.
                let isPlain = payer.name == nil || payer.accounts.count == 1 && payer.accounts[0].name == payer.name
                if !isPlain, let name = payer.name { add(name, payer.total, depth: 1) }
                for account in payer.accounts {
                    let depth = isPlain ? 1 : 2
                    add(account.name, account.total, depth: depth, account: account.id)
                    guard tax.showsTransactions else { continue }
                    for entry in account.entries {
                        let detail = [when.fullDay(entry.day), entry.number, entry.notes, entry.memo, entry.others.joined(separator: ", ")].filter { !$0.isEmpty }
                        add(entry.description, entry.amount, depth: depth + 1, detail: detail.joined(separator: " \u{B7} "))
                        rows[rows.count - 1].transaction = TransactionHeader(
                            id: entry.transaction, title: entry.description, amount: "", date: entry.day, currency: reply.currency, isVoided: false, hasReceipt: false)
                    }
                }
            }
        }
        return rows
    }

    /// A line for each transaction, whatever is shown.
    func taxCsv(_ reply: RunTaxReturn.Reply) -> String {
        var lines = [[
            say("Form"), say("Line", about: "of a tax return"), "TXF", say("Paid by or to"), say("Account"), say("Date"), say("Number"), say("Description"), say("Notes"), say("Memo"),
            say("Other accounts"), say("Amount"),
        ].map(Self.field)]
        for line in reply.lines {
            for payer in line.payers {
                for account in payer.accounts {
                    for entry in account.entries {
                        lines.append(
                            [Self.form(line), Self.title(ofTax: line.code, isKnown: line.isKnown), line.code, payer.name ?? "", account.name].map(Self.field) + [entry.day.rawValue]
                                + [entry.number, entry.description, entry.notes, entry.memo, entry.others.joined(separator: ", ")].map(Self.field) + [entry.amount.rawValue])
                    }
                }
            }
        }
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
