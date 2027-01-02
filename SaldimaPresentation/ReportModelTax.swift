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
            if lines.contains(where: { $0.line == "42" }), !lines.contains(where: { $0.line == "41" }) { caveats.append(say("If you keep goods in stock, enter what you had under Accounts on the return.")) }
            if lines.contains(where: { $0.line == "41" }) { caveats.append(say("What was in stock is not in the TXF file. Enter it in the tax program.")) }
        }
        let extras = TaxExtra.allCases.filter { extra in
            (extra.form == "Schedule E" ? filed.rentals : filed.businesses).contains { $0.sections.contains { $0.rows.contains { $0.line == extra.line } } }
        }
        let loans: [TaxExtra] = [.vehicleLoan, .rentalVehicleLoan]
        if report != .scheduleC { caveats += Self.caveats(of: filed.houses, in: filed.year) }
        if report == .scheduleE, filed.needsIncome { caveats.append(say("How much of the loss counts depends on your income. Enter it under Accounts on the return, Limit for losses.")) }
        if report == .scheduleE, filed.rentals.contains(where: { $0.sections.contains { $0.rows.contains { $0.line == "22" } } }) { caveats.append(say("The limit is for somebody who takes part in renting out, without other passive income or losses. What does not count now counts later.")) }
        // Before 2026 it is on the line for other interest, where it cannot be told from the rest.
        if extras.contains(where: { loans.contains($0) }), filed.year >= 2026 { caveats.append(say("Interest on a loan for a vehicle is not in the TXF file. Enter it in the tax program.")) }
        if extras.contains(where: { !loans.contains($0) }) { caveats.append(say("Depreciation, energy efficient buildings and the home office are not in the TXF file. Enter them in the tax program.")) }
        if report == .taxReturn, !filed.savings.isEmpty {
            caveats.append(say("The limits for an IRA and an HSA are not checked, and payments up to April 15 can count for the year before. They are not in the TXF file."))
        }
        if !filed.unplaced.isEmpty { caveats.append(say("No line of the return fits these accounts: \(filed.unplaced.joined(separator: ", ")).")) }
        if !filed.untold.isEmpty { caveats.append(say("Sales of shares are not in the TXF file. Enter them in the tax program.")) }
        return caveats.isEmpty ? nil : caveats.joined(separator: " ")
    }

    private static func caveats(of houses: [RentalHouse], in year: Int) -> [String] {
        var caveats: [String] = []
        let days = houses.compactMap { $0.days[String(year)] }
        if days.contains(where: \.isLeftOut) { caveats.append(say("A home that was rented out for fewer than 15 days does not belong on Schedule E, neither its rent nor its costs.")) }
        if days.contains(where: { $0.own > 0 && !$0.isLeftOut }) { caveats.append(say("You used a property yourself. Only the part of its costs for the rented days counts, and this report does not divide them.")) }
        return caveats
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
                    if let before = account.before { add(say("Balance before"), before, depth: depth + 1) }
                    for entry in account.entries {
                        let detail = [when.fullDay(entry.day), entry.number, entry.notes, entry.memo, entry.others.joined(separator: ", ")].filter { !$0.isEmpty }
                        add(entry.description, entry.amount, depth: depth + 1, detail: detail.joined(separator: " \u{B7} "))
                        rows[rows.count - 1].transaction = TransactionHeader(
                            id: entry.transaction, title: entry.description, amount: "", date: entry.day, currency: reply.currency, isVoided: false, hasReceipt: false)
                    }
                }
            }
        }
        if !reply.savings.isEmpty { add("Schedule 1", nil, heading: true) }
        for one in reply.savings {
            add(Self.title(of: one.kind), one.total, total: true)
            for account in one.accounts { add(account.name, account.amounts.first, depth: 1, account: account.id) }
        }
        return rows
    }

    /// The names of the lines are those of the form.
    private static func title(of kind: SavingsKind) -> String {
        switch kind {
        case .ira: "20  IRA deduction"
        case .spouse: "20  IRA deduction (spouse)"
        case .health: "13  Health savings account deduction"
        }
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
        for one in reply.savings {
            for account in one.accounts {
                lines.append(["Schedule 1", Self.title(of: one.kind), "", "", account.name].map(Self.field) + [String](repeating: "", count: 6) + [account.amounts.first?.rawValue ?? ""])
            }
        }
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    // MARK: Schedule C and E

    /// A letter for each house, when there are several.
    var houseColumns: [String] {
        guard let filed, report == .scheduleE, filed.houses.count > 1 else { return [] }
        return (0..<min(filed.houses.count, 3)).map(RentalHouse.letter)
    }

    /// Of one form: which house is which, and its days.
    private func houses(ofForm form: Int, _ reply: RunTaxReturn.Reply) -> [(title: String, detail: String)] {
        let start = (form - 1) * 3
        guard start < reply.houses.count else { return [] }
        return reply.houses[start..<min(start + 3, reply.houses.count)].enumerated().compactMap { place, house in
            guard reply.houses.count > 1 || !house.address.isEmpty else { return nil }
            let name = house.address.isEmpty ? say("Property \(String(house.number))") : house.address
            guard !house.address.isEmpty else { return ("\(RentalHouse.letter(ofPlace: place))  \(name)", "") }
            var facts = [TaxReturnModel.name(of: house.kind)]
            if let days = house.days[String(reply.year)] { facts += [say("Days rented") + ": \(days.rented)", say("Days you used it") + ": \(days.own)"] }
            return ("\(RentalHouse.letter(ofPlace: place))  \(name)", facts.joined(separator: " \u{B7} "))
        }
    }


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
        case "T": "All properties"
        default: "Part V: Other Expenses"
        }
    }

    private func forms(_ reply: RunTaxReturn.Reply) -> (name: String, all: [RunTaxReturn.Business]) {
        report == .scheduleE ? ("Schedule E", reply.rentals) : ("Schedule C", reply.businesses)
    }

    func businessRows(_ reply: RunTaxReturn.Reply) -> [Row] {
        let forms = forms(reply)
        var rows: [Row] = []
        let count = max(columns.count, 1)
        var isSumOfAll = false
        func add(_ title: String, _ amounts: [Amount], depth: Int = 0, account: Guid? = nil, heading: Bool = false, total: Bool = false, hidesNothing: Bool = false) {
            rows.append(Row(id: rows.count, title: title, depth: depth, amounts: fill(amounts, hidesNothing), account: account, isHeading: heading, isTotal: total))
        }
        /// A form with fewer houses leaves its last columns empty. One sum of all is at the end.
        func fill(_ amounts: [Amount], _ hidesNothing: Bool) -> [String] {
            let texts = amounts.map { hidesNothing && AmountText.direction($0) == .zero ? "" : AmountText.text($0, currency: reply.currency) }
            guard !amounts.isEmpty, amounts.count < count else { return texts }
            let blanks = [String](repeating: "", count: count - amounts.count)
            return isSumOfAll ? blanks + texts : texts + blanks
        }
        for business in forms.all {
            for section in business.sections {
                isSumOfAll = section.part == "T"
                let part = Self.title(ofPart: section.part)
                add(forms.all.count > 1 && !isSumOfAll ? "\(forms.name) (\(business.copy)), \(part)" : part, [], heading: true)
                if section.part == "E" {
                    for house in houses(ofForm: business.copy, reply) {
                        add(house.title, [])
                        rows[rows.count - 1].detail = house.detail
                    }
                }
                for row in section.rows {
                    // One account with the name of the line says nothing new.
                    let isPlain = row.line.isEmpty && row.accounts.count == 1
                    add(row.line.isEmpty ? row.name : "\(row.line)  \(row.name)", row.amounts, account: isPlain ? row.accounts[0].id : nil, total: row.isSum)
                    guard !isPlain else { continue }
                    // An account belongs to one house. The other columns have nothing of it.
                    for account in row.accounts { add(account.name, account.amounts, depth: 1, account: account.id, hidesNothing: !houseColumns.isEmpty) }
                }
            }
        }
        return rows
    }

    func businessCsv(_ reply: RunTaxReturn.Reply) -> String {
        var lines = [([say("Form"), say("Line", about: "of a tax return"), say("Name"), say("Account")] + (columns.isEmpty ? [say("Amount")] : columns)).map(Self.field)]
        let forms = forms(reply)
        for business in forms.all {
            let form = forms.name + (business.copy > 1 ? " (\(business.copy))" : "")
            if report == .scheduleE { for house in houses(ofForm: business.copy, reply) { lines.append([form, "1", house.title, house.detail].map(Self.field)) } }
            for row in business.sections.flatMap(\.rows) {
                lines.append([form, row.line, row.name, ""].map(Self.field) + row.amounts.map(\.rawValue))
                for account in row.accounts { lines.append([form, row.line, row.name, account.name].map(Self.field) + account.amounts.map(\.rawValue)) }
            }
        }
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
