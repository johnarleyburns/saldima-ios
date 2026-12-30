// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Shares by lot.
extension ReportModel {
    /// One column: its name, the amount in it, or the percent.
    private struct Column {
        let name: String
        var amount: ((RunShareLots.Sums) -> Amount)?
        var percent: ((RunShareLots.Sums, _ rate: Int?, _ openRate: Int?) -> Int?)?
    }

    private static func lotColumns(_ choices: LotChoices) -> [Column] {
        var columns = [Column(name: say("Bought", about: "money paid for shares"), amount: \.bought)]
        if choices.ages == .sales {
            columns += [
                .init(name: say("Sold within a year for"), amount: \.soldShort), .init(name: say("Cost of these"), amount: \.soldCostShort),
                .init(name: say("Sold after more than a year for"), amount: \.soldLong), .init(name: say("Cost of these"), amount: \.soldCostLong),
            ]
        } else {
            columns += [.init(name: say("Sold for"), amount: \.sold), .init(name: say("Cost of what was sold"), amount: \.soldCost)]
        }
        if choices.ages == .none {
            columns.append(.init(name: say("Gain"), amount: \.gain))
        } else {
            columns += [.init(name: say("Gain within a year"), amount: \.short), .init(name: say("Gain after more than a year"), amount: \.long)]
        }
        if choices.hasReturns { columns.append(.init(name: say("Gain, of the cost"), percent: { sums, _, _ in sums.returned })) }
        columns += [
            .init(name: say("Gain per year"), percent: { _, rate, _ in rate }), .init(name: say("Cost of the rest"), amount: \.cost), .init(name: say("Value of the rest"), amount: \.value),
        ]
        if choices.ages == .none {
            columns.append(.init(name: say("Unrealized"), amount: \.openGain))
        } else {
            columns += [.init(name: say("Unrealized within a year"), amount: \.openShort), .init(name: say("Unrealized after more than a year"), amount: \.openLong)]
        }
        if choices.hasReturns { columns.append(.init(name: say("Unrealized, of the cost"), percent: { sums, _, _ in sums.openReturned })) }
        return columns + [.init(name: say("Unrealized per year"), percent: { _, _, rate in rate })]
    }

    /// "A year" is what was chosen, and then the names say so.
    var lotColumnNames: [String] {
        guard lots.years != 1 else { return Self.lotColumns(lots).map(\.name) }
        let years = lots.years.formatted(.number.precision(.fractionLength(0...1)).locale(when.locale))
        return Self.lotColumns(lots).map(\.name).map { name in
            switch name {
            case say("Gain within a year"): say("Gain within \(years) years")
            case say("Gain after more than a year"): say("Gain after more than \(years) years")
            case say("Unrealized within a year"): say("Unrealized within \(years) years")
            case say("Unrealized after more than a year"): say("Unrealized after more than \(years) years")
            case say("Sold within a year for"): say("Sold within \(years) years for")
            case say("Sold after more than a year for"): say("Sold after more than \(years) years for")
            default: name
            }
        }
    }

    private func cells(_ sums: RunShareLots.Sums, _ rate: Int?, _ openRate: Int?, _ text: (Amount) -> String, _ percent: (Int?) -> String) -> [String] {
        Self.lotColumns(lots).map { column in column.amount.map { text($0(sums)) } ?? percent(column.percent?(sums, rate, openRate)) }
    }

    /// What one purchase or sale is in the columns.
    private func sums(_ entry: RunShareLots.Entry) -> RunShareLots.Sums {
        let none = Amount("0.00")!, cost = entry.cost ?? none, gain = entry.gain ?? none, isSale = entry.cost != nil
        var sums = RunShareLots.Sums(
            bought: isSale || entry.shares.hasPrefix("-") ? none : entry.value, soldCost: cost, sold: isSale || entry.shares.hasPrefix("-") ? entry.value : none,
            short: entry.isLong ? none : gain, long: entry.isLong ? gain : none, cost: none, value: none, openShort: none, openLong: none)
        sums.gain = gain
        if entry.isLong { (sums.soldLong, sums.soldCostLong) = (sums.sold, cost) } else { (sums.soldShort, sums.soldCostShort) = (sums.sold, cost) }
        return sums
    }

    /// Lots do not need a name in GnuCash.
    private func name(of lot: RunShareLots.Lot) -> String { lot.title.isEmpty ? say("No name") : lot.title }

    private func warnings(_ lot: RunShareLots.Lot, _ currency: String) -> [String] {
        [
            lots.warnings.contains(.mixed) && lot.isMixed ? say("Bought more than once") : nil,
            lots.warnings.contains(.belowZero) && lot.dropsBelowZero ? say("More sold than there were") : nil,
            lots.warnings.contains(.untitled) && lot.title.isEmpty ? say("This lot has no name") : nil,
            lots.warnings.contains(.gains) ? lot.written.map { say("The gain written in it is \(AmountText.text($0, currency: currency))") } : nil,
        ].compactMap(\.self)
    }

    func lotRows(_ reply: RunShareLots.Reply) -> [Row] {
        /// Nothing where nothing happened, so that what did can be seen.
        func text(_ amount: Amount) -> String { !amount.rawValue.contains { "1"..."9" ~= $0 } ? "" : AmountText.text(amount, currency: reply.currency) }
        func percent(_ rate: Int?) -> String { rate.map { (Double($0) / 10_000).formatted(.percent.precision(.fractionLength(1)).locale(when.locale)) } ?? "" }
        guard !reply.rows.isEmpty else { return [] }
        let count = Self.lotColumns(lots).count
        var rows: [Row] = []
        func entries(_ entries: [RunShareLots.Entry], _ code: String, depth: Int) {
            for entry in entries {
                var row = Row(id: rows.count, title: when.fullDay(entry.day), depth: depth, amounts: cells(sums(entry), nil, nil, text, percent), account: nil, isHeading: false, isTotal: false)
                let shares = AmountText.typed(entry.shares) + (code.isEmpty ? "" : " " + code)
                row.detail = depth > 1 ? say("\(shares), then \(AmountText.typed(entry.left))") : shares
                rows.append(row)
            }
        }
        for one in reply.rows {
            var heading = Row(id: rows.count, title: one.name, depth: 0, amounts: Array(repeating: "", count: count), account: one.account, isHeading: true, isTotal: false)
            if lots.warnings.contains(.balance), let held = one.held { heading.detail = say("The account has \(AmountText.typed(held)) shares, and its lots do not") }
            rows.append(heading)
            for lot in one.lots {
                var row = Row(id: rows.count, title: name(of: lot), depth: 1, amounts: cells(lot.sums, lot.rate, lot.openRate, text, percent), account: nil, isHeading: false, isTotal: false)
                let days = lot.closed.map { say("\(when.fullDay(lot.opened)) to \(when.fullDay($0))") } ?? say("Since \(when.fullDay(lot.opened))")
                let left = lot.closed == nil ? AmountText.typed(lot.shares) + (one.code.isEmpty ? "" : " " + one.code) : ""
                row.detail = ([days, left] + warnings(lot, reply.currency)).filter { !$0.isEmpty }.joined(separator: " \u{B7} ")
                rows.append(row)
                if lots.showsEntries { entries(lot.entries, one.code, depth: 2) }
            }
            if lots.listsUnsorted, !one.loose.isEmpty {
                rows.append(Row(id: rows.count, title: say("In no lot"), depth: 1, amounts: Array(repeating: "", count: count), account: nil, isHeading: false, isTotal: false))
                entries(one.loose, one.code, depth: 1)
            }
            if one.lots.count > 1 {
                rows.append(Row(id: rows.count, title: say("Total \(one.name)"), depth: 1, amounts: cells(one.sums, one.rate, one.openRate, text, percent), account: nil, isHeading: false, isTotal: true))
            }
        }
        rows.append(Row(
            id: rows.count, title: say("Total"), depth: 0, amounts: cells(reply.total, nil, nil, { AmountText.text($0, currency: reply.currency) }, percent), account: nil, isHeading: false, isTotal: true))
        return rows
    }

    func lotCsv(_ reply: RunShareLots.Reply) -> String {
        func rate(_ rate: Int?) -> String { rate.flatMap { try? Money(num: Int64($0), denom: 100).formatted(fraction: 100) } ?? "" }
        let head = [say("Name"), say("Symbol"), say("Lot"), say("Opened"), say("Closed", about: "a lot of shares"), say("Shares left")] + lotColumnNames
        func line(_ row: RunShareLots.Row, _ title: String, _ entry: RunShareLots.Entry) -> [String] {
            let isSale = entry.shares.hasPrefix("-"), day = entry.day.rawValue
            let start = [Self.field(row.name), Self.field(row.code), Self.field(title), isSale ? "" : day, isSale ? day : "", entry.left]
            return start + cells(sums(entry), nil, nil, \.rawValue, rate)
        }
        var lines: [[String]] = []
        for row in reply.rows {
            for lot in row.lots {
                let start = [Self.field(row.name), Self.field(row.code), Self.field(lot.title), lot.opened.rawValue, lot.closed?.rawValue ?? "", lot.shares]
                lines.append(start + cells(lot.sums, lot.rate, lot.openRate, \.rawValue, rate))
                if lots.showsEntries { for entry in lot.entries { lines.append(line(row, lot.title, entry)) } }
            }
            if lots.listsUnsorted { for entry in row.loose { lines.append(line(row, "", entry)) } }
        }
        let last: [String] = [Self.field(say("Total")), "", "", "", "", ""] + cells(reply.total, nil, nil, \.rawValue, rate)
        return ([head.map(Self.field)] + lines + [last]).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    public static func name(of warning: LotChoices.Warning) -> String {
        switch warning {
        case .mixed: say("A lot was bought in more than one step")
        case .belowZero: say("More was sold from a lot than there was")
        case .untitled: say("A lot has no name")
        case .gains: say("The gain in the book is another one")
        case .unsorted: say("Purchases or sales are in no lot")
        case .balance: say("The account has more or less than its lots")
        }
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
        guard let kept, kept.loose > 0, lots.warnings.contains(.unsorted) else { return nil }
        let loose = "\(kept.loose)"
        return say("Purchases and sales that are in no lot are not counted: \(loose).")
    }
}
