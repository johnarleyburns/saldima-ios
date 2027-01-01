// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Reports about customers, vendors, employees and jobs.
extension ReportModel {
    /// Who or what the report is about.
    public struct Party: Equatable, Sendable {
        public let id: Guid
        public let name: String
        public let kind: BusinessKind
        public let isJob: Bool

        public init(id: Guid, name: String, kind: BusinessKind, isJob: Bool = false) { (self.id, self.name, self.kind, self.isJob) = (id, name, kind, isJob) }
    }

    public static func name(of order: CustomerChoices.Order) -> String {
        switch order {
        case .name: say("Name")
        case .profit: say("Net profit")
        case .markup: say("Percent of the sales")
        case .sales: say("Sales")
        case .costs: say("Costs")
        }
    }

    private static func ages() -> [String] {
        [
            say("Paid ahead"), say("Not due yet"), say("1 to 30 days late"), say("31 to 60 days late"), say("61 to 90 days late"), say("More than 90 days late"),
        ]
    }

    private func word(_ line: RunParty.Line) -> String {
        switch line.kind {
        case .payment: say("Payment")
        case .creditNote: say("Credit note")
        case .document: (party?.kind ?? .invoice).pick(say("Invoice"), say("Bill"), say("Expense voucher"))
        }
    }

    private func isZero(_ amount: Amount) -> Bool { AmountText.direction(amount) == .zero }

    /// "000123", or "000123 ($50.00), 000124 ($20.00)" when one payment was for several.
    private func paidFor(_ line: RunParty.Line, _ currency: String) -> String {
        // One that was all for one invoice says enough.
        guard line.paid.count == line.paidAmounts.count, line.paid.count > 1 || line.paidAmounts.first != Self.turned(line.amount) else { return line.paid.joined(separator: ", ") }
        return zip(line.paid, line.paidAmounts).map { "\($0) (\(AmountText.text($1, currency: currency)))" }.joined(separator: ", ")
    }

    func partyRows(_ reply: RunParty.Reply) -> [Row] {
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        var rows: [Row] = []
        func add(_ title: String, _ amount: String, detail: String = "", balance: String = "", heading: Bool = false, total: Bool = false, _ parts: [Part] = []) {
            var row = Row(id: rows.count, title: title, depth: 0, amounts: [amount], account: nil, isHeading: heading, isTotal: total)
            (row.detail, row.balance, row.parts) = (detail, balance, parts)
            rows.append(row)
        }
        if !isZero(reply.before) { add(say("Open before"), text(reply.before)) }
        for line in reply.lines {
            var detail = [when.fullDay(line.day)]
            if line.kind == .document, line.isSettled { detail.append(say("Paid")) } else if line.kind == .document, let due = line.due { detail.append(say("due \(when.fullDay(due))")) }
            if !line.paid.isEmpty { detail.append(say("for \(paidFor(line, reply.currency))")) }
            if !line.text.isEmpty { detail.append(line.text) }
            let parts = showsTax ? [line.net.map { Part(title: say("Without tax"), amount: text($0)) }, line.tax.map { Part(title: say("Tax"), amount: text($0)) }] : []
            add([word(line), line.number].filter { !$0.isEmpty }.joined(separator: " "), text(line.amount), detail: detail.joined(separator: " \u{B7} "), balance: text(line.balance), parts.compactMap(\.self))
        }
        guard !rows.isEmpty else { return [] }
        let isAhead = AmountText.direction(reply.balance) == .negative
        add(
            isAhead ? say("Paid ahead") : say("Open"), text(isAhead ? Self.turned(reply.balance) : reply.balance), total: true,
            [Part(title: say("Added"), amount: text(reply.raised)), Part(title: say("Paid or credited"), amount: text(reply.lowered))]
                + (showsTax ? [Part(title: say("Without tax"), amount: text(reply.net)), Part(title: say("Tax"), amount: text(reply.tax))] : []))
        let ages = zip(Self.ages(), reply.ages).filter { !isZero($0.1) }
        if !ages.isEmpty {
            add(say("What is due"), "", heading: true)
            for (index, age) in ages.enumerated() { add(age.0, text(index == 0 && age.0 == say("Paid ahead") ? Self.turned(age.1) : age.1)) }
        }
        return rows
    }

    private static func turned(_ amount: Amount) -> Amount { Amount(amount.rawValue.hasPrefix("-") ? String(amount.rawValue.dropFirst()) : "-" + amount.rawValue) ?? amount }

    // MARK: By age

    public static func name(of order: AgingChoices.Order) -> String {
        switch order {
        case .name: say("Name")
        case .total: say("Total")
        case .oldest: say("What is late the longest")
        }
    }

    static var agingColumns: [String] { ages() + [say("Total")] }

    func agingRows(_ reply: RunAging.Reply) -> [Row] {
        var rows: [Row] = []
        for group in reply.groups {
            func texts(_ amounts: [Amount]) -> [String] { amounts.map { AmountText.text($0, currency: group.currency) } }
            if reply.groups.count > 1 { rows.append(Row(id: rows.count, title: group.currency, depth: 0, amounts: [], account: nil, isHeading: true, isTotal: false)) }
            for one in group.rows {
                var row = Row(id: rows.count, title: one.name.isEmpty ? say("No name") : one.name, depth: 0, amounts: texts(one.amounts), account: nil, isHeading: false, isTotal: false)
                if aging.showsAddress { row.detail = one.address.joined(separator: ", ") }
                rows.append(row)
            }
            rows.append(Row(id: rows.count, title: say("Total"), depth: 0, amounts: texts(group.total), account: nil, isHeading: false, isTotal: true))
        }
        return rows
    }

    func agingCsv(_ reply: RunAging.Reply) -> String {
        var lines = [([say("Name"), say("Address"), say("Currency")] + Self.agingColumns).map(Self.field)]
        for group in reply.groups {
            for one in group.rows { lines.append([one.name, one.address.joined(separator: ", "), group.currency].map(Self.field) + one.amounts.map(\.rawValue)) }
            lines.append([say("Total"), "", group.currency].map(Self.field) + group.total.map(\.rawValue))
        }
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    func customerRows(_ reply: RunCustomers.Reply) -> [Row] {
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        guard !reply.rows.isEmpty else { return [] }
        return (reply.rows + [reply.total]).enumerated().map { index, one in
            let isTotal = index == reply.rows.count
            var row = Row(
                id: index, title: isTotal ? say("Total") : title(one), depth: 0, amounts: [text(one.profit)], account: nil, isHeading: false, isTotal: isTotal)
            row.balance = one.markup.map(percent) ?? ""
            row.parts = [Part(title: say("Sales"), amount: text(one.sales))] + (customers.showsCosts ? [Part(title: say("Costs"), amount: text(one.costs))] : [])
            return row
        }
    }

    private func title(_ row: RunCustomers.Row) -> String { row.customer == nil ? say("Without a customer") : row.name.isEmpty ? say("No name") : row.name }
    private func percent(_ whole: Int) -> String { (Double(whole) / 100).formatted(.percent.precision(.fractionLength(0)).locale(when.locale)) }

    // MARK: To take away

    /// How many columns at the start are words.
    private typealias Table = (lines: [[String]], words: Int, totals: Int)

    private func table(_ reply: RunParty.Reply, day: (Day) -> String, amount: (Amount) -> String) -> Table {
        var lines = [[
            say("Date"), say("Due"), say("Kind"), say("Number"), say("Description"), say("Without tax"), say("Tax"), say("Added"), say("Paid or credited"), say("Balance"),
        ]]
        if !isZero(reply.before) { lines.append([say("Open before"), "", "", "", "", "", "", "", "", amount(reply.before)]) }
        for line in reply.lines {
            let isUp = AmountText.direction(line.amount) != .negative
            let text = line.text.isEmpty ? line.paid.isEmpty ? "" : say("for \(paidFor(line, reply.currency))") : line.text
            lines.append([
                day(line.day), line.due.map(day) ?? "", word(line), line.number, text, line.net.map(amount) ?? "", line.tax.map(amount) ?? "",
                isUp ? amount(line.amount) : "", isUp ? "" : amount(Self.turned(line.amount)), amount(line.balance),
            ])
        }
        lines.append([say("Total"), "", "", "", "", amount(reply.net), amount(reply.tax), amount(reply.raised), amount(reply.lowered), amount(reply.balance)])
        return (lines, 5, 1)
    }

    private func ages(_ reply: RunParty.Reply, amount: (Amount) -> String) -> Table {
        ([Self.ages(), reply.ages.map(amount)], 0, 0)
    }

    private func table(_ reply: RunCustomers.Reply, amount: (Amount) -> String, share: (Int) -> String) -> Table {
        let head = [say("Name"), say("Net profit"), say("Percent of the sales"), say("Sales")] + (customers.showsCosts ? [say("Costs")] : [])
        func line(_ name: String, _ row: RunCustomers.Row) -> [String] {
            [name, amount(row.profit), row.markup.map(share) ?? "", amount(row.sales)] + (customers.showsCosts ? [amount(row.costs)] : [])
        }
        return ([head] + reply.rows.map { line(title($0), $0) } + [line(say("Total"), reply.total)], 1, 1)
    }

    private func csv(_ table: Table) -> String {
        table.lines.enumerated().map { index, line in
            line.enumerated().map { index == 0 || $0.offset < table.words ? Self.field($0.element) : $0.element }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }

    private func html(_ table: Table) -> String {
        "<table>" + table.lines.enumerated().map { index, line in
            let tag = index == 0 ? "th" : "td", style = index > 0 && index >= table.lines.count - table.totals ? " class=\"t\"" : ""
            return "<tr" + style + ">" + line.enumerated().map { "<" + tag + ($0.offset < table.words ? "" : " class=\"n\"") + ">" + PrintedPage.safe($0.element) + "</" + tag + ">" }.joined() + "</tr>"
        }.joined() + "</table>"
    }

    func partyCsv(_ reply: RunParty.Reply) -> String {
        csv(table(reply, day: { $0.rawValue }, amount: { $0.rawValue })) + "\n" + csv(ages(reply) { $0.rawValue })
    }

    func partyTables(_ reply: RunParty.Reply) -> String {
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        return html(table(reply, day: when.fullDay, amount: text)) + "<p></p>" + html(ages(reply, amount: text))
    }

    func customerCsv(_ reply: RunCustomers.Reply) -> String { csv(table(reply, amount: { $0.rawValue }, share: { String($0) })) }
    func customerTable(_ reply: RunCustomers.Reply) -> String { html(table(reply, amount: { AmountText.text($0, currency: reply.currency) }, share: percent)) }
}
