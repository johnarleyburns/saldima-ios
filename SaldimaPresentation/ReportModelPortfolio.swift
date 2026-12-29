// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Shares and funds.
extension ReportModel {
    public static func name(of basis: PortfolioChoices.Basis) -> String {
        switch basis {
        case .average: say("All at their average cost")
        case .firstIn: say("The oldest shares first")
        case .lastIn: say("The newest shares first")
        }
    }

    public static func name(of fees: PortfolioChoices.Fees) -> String {
        switch fees {
        case .inBasis: say("A part of the cost")
        case .inGain: say("Taken from the gain")
        case .leftOut: say("Left out")
        }
    }

    static func gainColumns(_ choices: PortfolioChoices) -> [String] {
        [
            say("Value"), say("Cost"), say("Money in"), say("Money out"), say("Realized gain"), say("Unrealized gain"), say("Total gain"), say("Gain in percent"),
            say("Dividends"),
        ] + (choices.fees == .leftOut ? [] : [say("Fees")]) + [say("Total return"), say("Return in percent")]
    }

    private func cells(_ sums: RunPortfolio.Sums, _ amount: (Amount) -> String, _ rate: (Int) -> String) -> [String] {
        [sums.value, sums.basis, sums.moneyIn, sums.moneyOut, sums.realized, sums.unrealized, sums.gain].map(amount) + [sums.rateOfGain.map(rate) ?? "", amount(sums.income)]
            + (portfolio.fees == .leftOut ? [] : [amount(sums.fees)]) + [amount(sums.back), sums.rateOfReturn.map(rate) ?? ""]
    }

    func portfolioRows(_ reply: RunPortfolio.Reply) -> [Row] {
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        func percent(_ rate: Int) -> String { (Double(rate) / 10_000).formatted(.percent.precision(.fractionLength(2)).locale(when.locale)) }
        func amounts(_ sums: RunPortfolio.Sums) -> [String] { report == .investments ? [text(sums.value)] : cells(sums, text, percent) }
        guard !reply.rows.isEmpty else { return [] }
        var rows = reply.rows.enumerated().map { index, one in
            var row = Row(id: index, title: one.name, depth: 0, amounts: amounts(one.sums), account: one.account, isHeading: false, isTotal: false)
            let shares = AmountText.typed(one.shares) + (one.code.isEmpty ? "" : " " + one.code)
            row.detail = one.price.flatMap(Amount.init).map { say("\(shares) at \(AmountText.text($0, currency: one.currency))") } ?? shares
            return row
        }
        rows.append(Row(id: rows.count, title: say("Total"), depth: 0, amounts: amounts(reply.total), account: nil, isHeading: false, isTotal: true))
        return rows
    }

    func portfolioCsv(_ reply: RunPortfolio.Reply) -> String {
        func rate(_ rate: Int) -> String { (try? Money(num: Int64(rate), denom: 100).formatted(fraction: 100)) ?? "" }
        func amounts(_ sums: RunPortfolio.Sums) -> [String] { report == .investments ? [sums.value.rawValue] : cells(sums, { $0.rawValue }, rate) }
        let head = [say("Name"), say("Symbol"), say("Shares"), say("Price"), say("Currency")] + (report == .investments ? [say("Value")] : Self.gainColumns(portfolio))
        let lines = reply.rows.map { [Self.field($0.name), Self.field($0.code), $0.shares, $0.price ?? "", $0.currency] + amounts($0.sums) }
        return ([head.map(Self.field)] + lines + [[Self.field(say("Total")), "", "", "", ""] + amounts(reply.total)]).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
