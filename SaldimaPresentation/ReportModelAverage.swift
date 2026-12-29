// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Shares at average cost.
extension ReportModel {
    static var averageColumns: [String] {
        [
            say("Paid"), say("Dividends"), say("Sold for"), say("Fees"), say("Cost of what was sold"), say("Gain before fees"), say("Gain after fees"), say("Gain in the book"),
            say("Cost of the rest"), say("Cost per share"), say("Gain so far"), say("Gain and dividends so far"),
        ]
    }

    static func name(of kind: RunAverageCost.Kind) -> String {
        switch kind {
        case .opened: say("First bought")
        case .bought: say("Bought more")
        case .sold: say("Sold")
        case .soldShort: say("Sold short")
        case .soldMoreShort: say("Sold more short")
        case .coveredShort: say("Bought back")
        case .dividend: say("Dividend")
        case .dividendOwed: say("Dividend owed")
        case .reinvested: say("Dividend in shares")
        case .returned: say("Money back")
        case .distribution: say("Gain without money")
        case .gain: say("Gain written down")
        case .split: say("Split")
        case .merged: say("Merged")
        case .other: say("Other")
        }
    }

    func averageRows(_ reply: RunAverageCost.Reply) -> [Row] {
        func full(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        /// Nothing where nothing happened.
        func text(_ amount: Amount) -> String { amount.rawValue.contains { "1"..."9" ~= $0 } ? full(amount) : "" }
        func sums(_ sums: RunAverageCost.Sums, _ text: (Amount) -> String) -> [String] {
            [sums.paid, sums.dividend, sums.sold, sums.fees, sums.soldCost, sums.gross, sums.net, sums.written].map(text)
        }
        guard let last = reply.steps.last else { return [] }
        var rows = [Row(id: 0, title: reply.name, depth: 0, amounts: Self.averageColumns.map { _ in "" }, account: reply.account, isHeading: true, isTotal: false)]
        for step in reply.steps {
            var row = Row(
                id: rows.count, title: step.words.isEmpty ? Self.name(of: step.kind) : step.words, depth: 0,
                amounts: sums(step.sums, text) + [step.cost, step.each, step.soFar, step.withDividends].map(full), account: nil, isHeading: false, isTotal: false)
            let unit = reply.code.isEmpty ? "" : " " + reply.code
            row.detail = [when.fullDay(step.day), Self.name(of: step.kind), step.moved == "0" ? "" : AmountText.typed(step.moved) + unit, say("Now \(AmountText.typed(step.left) + unit)")]
                .filter { !$0.isEmpty }.joined(separator: " \u{B7} ")
            row.transaction = TransactionHeader(id: step.id, title: row.title, amount: "", date: step.day, currency: reply.currency, isVoided: false, hasReceipt: false)
            rows.append(row)
        }
        rows.append(Row(
            id: rows.count, title: say("Total"), depth: 0, amounts: sums(reply.total, full) + [last.cost, last.each, last.soFar, last.withDividends].map(full), account: nil, isHeading: false, isTotal: true))
        return rows
    }

    func averageCsv(_ reply: RunAverageCost.Reply) -> String {
        func sums(_ sums: RunAverageCost.Sums) -> [String] { [sums.paid, sums.dividend, sums.sold, sums.fees, sums.soldCost, sums.gross, sums.net, sums.written].map(\.rawValue) }
        let head = [say("Date"), say("Description"), say("Kind"), say("Shares"), say("Shares left")] + Self.averageColumns
        let lines = reply.steps.map { step in
            [step.day.rawValue, Self.field(step.words), Self.field(Self.name(of: step.kind)), step.moved, step.left] + sums(step.sums)
                + [step.cost, step.each, step.soFar, step.withDividends].map(\.rawValue)
        }
        return ([head.map(Self.field)] + lines + [[Self.field(say("Total")), "", "", "", ""] + sums(reply.total) + ["", "", "", ""]]).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
