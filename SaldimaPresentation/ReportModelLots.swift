// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Shares by lot.
extension ReportModel {
    static var lotColumns: [String] {
        [
            say("Bought", about: "money paid for shares"), say("Sold for"), say("Cost of what was sold"), say("Gain within a year"), say("Gain after more than a year"), say("Gain per year"),
            say("Cost of the rest"), say("Value of the rest"), say("Unrealized within a year"), say("Unrealized after more than a year"), say("Unrealized per year"),
        ]
    }

    private func cells(_ sums: RunShareLots.Sums, _ rate: String, _ openRate: String, _ text: (Amount) -> String) -> [String] {
        [sums.bought, sums.sold, sums.soldCost, sums.short, sums.long].map(text) + [rate] + [sums.cost, sums.value, sums.openShort, sums.openLong].map(text) + [openRate]
    }

    /// Lots do not need a name in GnuCash.
    private func name(of lot: RunShareLots.Lot) -> String { lot.title.isEmpty ? say("No name") : lot.title }

    func lotRows(_ reply: RunShareLots.Reply) -> [Row] {
        /// Nothing where nothing happened, so that what did can be seen.
        func text(_ amount: Amount) -> String { !amount.rawValue.contains { "1"..."9" ~= $0 } ? "" : AmountText.text(amount, currency: reply.currency) }
        func percent(_ rate: Int?) -> String { rate.map { (Double($0) / 10_000).formatted(.percent.precision(.fractionLength(1)).locale(when.locale)) } ?? "" }
        guard !reply.rows.isEmpty else { return [] }
        var rows: [Row] = []
        for one in reply.rows {
            rows.append(Row(id: rows.count, title: one.name, depth: 0, amounts: Self.lotColumns.map { _ in "" }, account: one.account, isHeading: true, isTotal: false))
            for lot in one.lots {
                var row = Row(id: rows.count, title: name(of: lot), depth: 1, amounts: cells(lot.sums, percent(lot.rate), percent(lot.openRate), text), account: nil, isHeading: false, isTotal: false)
                let days = lot.closed.map { say("\(when.fullDay(lot.opened)) to \(when.fullDay($0))") } ?? say("Since \(when.fullDay(lot.opened))")
                let left = lot.closed == nil ? AmountText.typed(lot.shares) + (one.code.isEmpty ? "" : " " + one.code) : ""
                row.detail = [days, left, lot.isMixed ? say("Bought more than once") : ""].filter { !$0.isEmpty }.joined(separator: " \u{B7} ")
                rows.append(row)
            }
            if one.lots.count > 1 { rows.append(Row(id: rows.count, title: say("Total \(one.name)"), depth: 1, amounts: cells(one.sums, "", "", text), account: nil, isHeading: false, isTotal: true)) }
        }
        rows.append(Row(id: rows.count, title: say("Total"), depth: 0, amounts: cells(reply.total, "", "") { AmountText.text($0, currency: reply.currency) }, account: nil, isHeading: false, isTotal: true))
        return rows
    }

    func lotCsv(_ reply: RunShareLots.Reply) -> String {
        func rate(_ rate: Int?) -> String { rate.flatMap { try? Money(num: Int64($0), denom: 100).formatted(fraction: 100) } ?? "" }
        let head = [say("Name"), say("Symbol"), say("Lot"), say("Opened"), say("Closed", about: "a lot of shares"), say("Shares left")] + Self.lotColumns
        let lines = reply.rows.flatMap { row in
            row.lots.map { lot in
                [Self.field(row.name), Self.field(row.code), Self.field(lot.title), lot.opened.rawValue, lot.closed?.rawValue ?? "", lot.shares] + cells(lot.sums, rate(lot.rate), rate(lot.openRate)) { $0.rawValue }
            }
        }
        return ([head.map(Self.field)] + lines + [[Self.field(say("Total")), "", "", "", "", ""] + cells(reply.total, "", "") { $0.rawValue }]).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    /// Something is in no lot yet.
    public var canMakeLots: Bool { (kept?.loose ?? 0) > 0 }

    /// Says what went wrong, or nothing.
    public func makeLots() async -> String? {
        do {
            _ = try await tools.call(MakeShareLots(accounts: lots.accounts))
            await load()
            return nil
        } catch {
            guard let found = LoadTrouble(error) else { return nil }
            if case .refused(let words) = found { return words }
            return found.short
        }
    }

    var lotCaveat: String? {
        guard let kept, kept.loose > 0 else { return nil }
        let loose = "\(kept.loose)"
        return say("Purchases and sales that are in no lot are not counted: \(loose).")
    }
}
