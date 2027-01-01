// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The American tax return, line by line.
extension ReportModel {
    /// The file for programs that make returns.
    public var txf: String? { filed?.txf }
    /// Something is on a Schedule C.
    public var hasBusinesses: Bool { filed?.businesses.isEmpty == false }

    public var hasRentals: Bool { filed?.rentals.isEmpty == false }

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
        let lines = filed.businesses.flatMap { $0.sections.flatMap(\.rows) }
        if report == .scheduleC, !lines.isEmpty {
            if lines.contains(where: { $0.line == "24b" }), filed.settings.meals < 100 { caveats.append(say("Only the part of the meals that can be deducted is counted.")) }
            if lines.contains(where: { $0.line == "42" }) { caveats.append(say("Lines 35 and 41, what was in stock, are not in this report.")) }
        }
        let extras = TaxExtra.allCases.filter { extra in
            (extra.form == "Schedule E" ? filed.rentals : filed.businesses).contains { $0.sections.contains { $0.rows.contains { $0.line == extra.line } } }
        }
        if !extras.isEmpty { caveats.append(say("Depreciation, energy efficient buildings and the home office are not in the TXF file. Enter them in the tax program.")) }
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

    // MARK: Schedule C

    /// For a business of a couple: the whole, and each of the two.
    var coupleColumns: [String] {
        guard let filed, report == .scheduleC, filed.settings.use == .jointVenture else { return [] }
        return [say("Together")] + TaxReturnModel.names(of: filed.settings)
    }

    /// The names of the parts are those of the form, which is English.
    private static func title(ofPart part: String) -> String {
        switch part {
        case "I": "Part I: Income"
        case "II": "Part II: Expenses"
        case "III": "Part III: Cost of Goods Sold"
        case "E": "Part I: Rental Real Estate and Royalties"
        default: "Part V: Other Expenses"
        }
    }

    private func forms(_ reply: RunTaxReturn.Reply) -> (name: String, all: [RunTaxReturn.Business]) {
        report == .scheduleE ? ("Schedule E", reply.rentals) : ("Schedule C", reply.businesses)
    }

    func businessRows(_ reply: RunTaxReturn.Reply) -> [Row] {
        let forms = forms(reply)
        var rows: [Row] = []
        func add(_ title: String, _ amounts: [Amount], depth: Int = 0, account: Guid? = nil, heading: Bool = false, total: Bool = false) {
            rows.append(Row(id: rows.count, title: title, depth: depth, amounts: amounts.map { AmountText.text($0, currency: reply.currency) }, account: account, isHeading: heading, isTotal: total))
        }
        for business in forms.all {
            for section in business.sections {
                let part = Self.title(ofPart: section.part)
                add(forms.all.count > 1 ? "\(forms.name) (\(business.copy)), \(part)" : part, [], heading: true)
                for row in section.rows {
                    // One account with the name of the line says nothing new.
                    let isPlain = row.line.isEmpty && row.accounts.count == 1
                    add(row.line.isEmpty ? row.name : "\(row.line)  \(row.name)", row.amounts, account: isPlain ? row.accounts[0].id : nil, total: row.isSum)
                    guard !isPlain else { continue }
                    for account in row.accounts { add(account.name, account.amounts, depth: 1, account: account.id) }
                }
            }
        }
        return rows
    }

    func businessCsv(_ reply: RunTaxReturn.Reply) -> String {
        var lines = [([say("Form"), say("Line", about: "of a tax return"), say("Name"), say("Account")] + (coupleColumns.isEmpty ? [say("Amount")] : coupleColumns)).map(Self.field)]
        let forms = forms(reply)
        for business in forms.all {
            let form = forms.name + (business.copy > 1 ? " (\(business.copy))" : "")
            for row in business.sections.flatMap(\.rows) {
                lines.append([form, row.line, row.name, ""].map(Self.field) + row.amounts.map(\.rawValue))
                for account in row.accounts { lines.append([form, row.line, row.name, account.name].map(Self.field) + account.amounts.map(\.rawValue)) }
            }
        }
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
