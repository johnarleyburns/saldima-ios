// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// A report that is drawn, with its numbers below it.
extension ReportModel {
    /// What is drawn. The numbers in words are in `rows`.
    public struct Picture: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case bars, stackedBars, line, ring }

        public struct Series: Equatable, Identifiable, Sendable {
            public enum Colour: Equatable, Sendable { case one(Int), rest, good, bad }

            public let id: Int
            public let name: String
            public let colour: Colour
            /// Only for drawing. One for each point.
            public let values: [Double]
        }

        public let kind: Kind
        /// Short, below the picture.
        public let labels: [String]
        public let series: [Series]
        /// The values are parts of one.
        public let isShare: Bool
        /// Where among the labels each value stands. Nil when there is one for each.
        public var places: [Int]?
    }

    public static func name(of step: ChartChoices.Step) -> String {
        switch step {
        case .day: say("Day")
        case .week: say("Week")
        case .twoWeeks: say("Two weeks")
        case .month: say("Month")
        case .quarter: say("Quarter")
        case .halfYear: say("Half year")
        case .year: say("Year")
        }
    }

    public static func name(of order: ChartChoices.Order) -> String {
        switch order {
        case .amount: say("Amount")
        case .code: say("Account code")
        case .name: say("Name")
        }
    }

    /// Two lines and what is left of them, instead of accounts.
    public var hasNet: Bool { report == .netWorth || report == .incomeAndExpenses || report == .cashFlowChart }
    /// The accounts of one kind.
    public var isOfAccounts: Bool { !hasNet && report != .averageBalance && report != .balanceForecast && report != .securities && report != .priceChart }
    /// Something that comes and goes, and not a balance.
    public var isFlow: Bool { report != .netWorth && report != .assetChart && report != .liabilityChart && report != .balanceForecast && report != .securities && report != .priceChart }
    /// What is shown. Not each report has every way.
    public var chartView: ChartChoices.View { report == .securities ? .divided : !isOfAccounts || chart.view == .weekdays && !isFlow ? .overTime : chart.view }
    private var isDivided: Bool { chartView == .divided }

    private func name(of line: RunChart.Series) -> String {
        switch line.kind {
        case .account, .unit: line.name
        case .price: say("Price")
        case .other: say("Other", about: "the smaller accounts together")
        case .part(let part): Self.title(of: part)
        case .net: report == .netWorth ? say("Net worth") : report == .cashFlowChart ? say("Difference") : say("Net profit")
        case .moneyIn: say("Money in")
        case .moneyOut: say("Money out")
        case .average: say("Average")
        case .highest: say("Highest")
        case .lowest: say("Lowest")
        case .weekdays: say("Amount")
        case .balance: say("Balance")
        case .reserve: say("Reserve")
        case .goal: say("Goal")
        }
    }

    private func shown(_ reply: RunChart.Reply) -> [RunChart.Series] {
        reply.series.filter { line in
            switch line.kind {
            case .part: chart.hasBoth
            case .moneyIn, .moneyOut: report == .averageBalance || chart.hasBoth
            case .net: chart.hasNet
            default: true
            }
        }
    }

    /// Parts of a whole were asked for, but something is negative.
    private func lacksShares(_ reply: RunChart.Reply) -> Bool { chart.hasShares && isOfAccounts && chartView == .overTime && reply.series.contains { $0.shares.isEmpty } }
    private func showsShares(_ reply: RunChart.Reply) -> Bool { chart.hasShares && isOfAccounts && chartView == .overTime && !lacksShares(reply) }

    public var picture: Picture? {
        if report == .budgetChart { return budgetPicture }
        guard let drawn, !drawn.series.isEmpty else { return nil }
        if chartView == .weekdays {
            guard let line = drawn.series.first, line.amounts.count == 7 else { return nil }
            return Picture(
                kind: .bars, labels: when.weekdays.map(\.short),
                series: [.init(id: 0, name: title, colour: .one(0), values: when.weekdays.map { Double(line.amounts[$0.index].rawValue) ?? 0 })], isShare: false)
        }
        if report == .priceChart { return pricePicture(drawn) }
        let isShare = showsShares(drawn), lines = report == .averageBalance ? drawn.series.filter { $0.kind == .average } : shown(drawn)
        guard !lines.isEmpty else { return nil }
        return Picture(
            kind: isDivided ? .ring : chart.look == .line ? .line : chart.isStacked && isOfAccounts ? .stackedBars : .bars,
            labels: drawn.points.map { short($0, from: drawn.points.first.map { $0.from ?? $0.to }, until: drawn.points.last?.to) },
            series: lines.enumerated().map { index, line in
                let colour: Picture.Series.Colour = switch line.kind {
                case .account, .unit: .one(index)
                case .price: .one(0)
                case .other, .reserve: .rest
                case .balance: .one(0)
                case .goal: .good
                case .net, .average, .weekdays: .one(0)
                case .moneyIn, .highest: .good
                case .moneyOut, .lowest: .bad
                case .part(let part): part == .assets || part == .income ? .good : .bad
                }
                // Debts and expenses are drawn upwards, beside what they take from.
                let isMinus = line.kind == .part(.liabilities) || line.kind == .part(.expenses)
                return .init(id: index, name: name(of: line), colour: colour, values: isShare ? line.shares : line.amounts.map { (Double($0.rawValue) ?? 0) * (isMinus ? -1 : 1) })
            },
            isShare: isShare)
    }

    /// The days between two prices are as wide as they were long.
    private func pricePicture(_ reply: RunChart.Reply) -> Picture? {
        guard let first = reply.points.first?.to, let last = reply.points.last?.to, let line = reply.series.first, let start = when.date(of: first) else { return nil }
        let days = max(0, first.days(to: last)), most = 120, slots = min(days, most)
        let places = reply.points.map { days == 0 ? 0 : (first.days(to: $0.to) * slots * 2 + days) / (days * 2) }
        let labels = (0...slots).map { slot in
            // From noon, so that the hour that is lost in spring does not matter.
            let day = when.dayOf(start.addingTimeInterval(43_200 + 86_400 * Double(slots == 0 ? 0 : slot * days / slots)))
            return short(.init(from: nil, to: day), from: first, until: last)
        }
        return Picture(
            kind: chart.look == .line ? .line : .bars, labels: labels, series: [.init(id: 0, name: name(of: line), colour: .one(0), values: line.amounts.map { Double($0.rawValue) ?? 0 })],
            isShare: false, places: places)
    }

    /// What a chart of prices is about, and what else it could be.
    public var units: [UnitCard] { drawn?.units ?? [] }
    public var unit: UnitCard? {
        get { chart.unit ?? drawn?.unit }
        set { chart.unit = newValue }
    }
    public var priceCurrency: UnitCard? {
        get { chart.currency ?? units.first }
        set { chart.currency = newValue == units.first ? nil : newValue }
    }

    public func name(of unit: UnitCard) -> String { unit.isCurrency ? when.locale.localizedString(forCurrencyCode: unit.code) ?? unit.code : unit.name.isEmpty ? unit.code : unit.name }

    public static func name(of quotes: ChartChoices.Quotes) -> String {
        switch quotes {
        case .paid: say("What was paid")
        case .mean: say("The mean of what was paid")
        case .list: say("The prices in the book")
        }
    }

    /// Instead of the picture.
    public var nothingToDraw: String? {
        if let noBudget { return noBudget }
        if report == .transactionBreakdown, isKnown, rows.isEmpty { return account == nil ? say("Choose an account.") : say("Nothing happened in this time.") }
        if report == .taxReturn, isKnown, rows.isEmpty { return say("No account with money in this time is on the return.") }
        if let averaged, averaged.steps.isEmpty { return averaged.account == nil ? say("There are no shares in this book.") : say("Nothing happened in this time.") }
        if report == .shareLots, isKnown, rows.isEmpty { return say("No shares are in lots in this time. GnuCash on a computer can put them into lots.") }
        guard let drawn, drawn.series.isEmpty else { return nil }
        if report == .priceChart { return say("There are no prices in this time.") }
        return say("There is nothing to draw in this time.")
    }

    var chartCaveat: String? {
        drawn.map(lacksShares) == true ? say("With a negative amount there is no whole to divide, so these are amounts.") : nil
    }

    /// With the year when it is not the last one, unless each day comes only once anyway. The days with their years stand above.
    private func short(_ point: RunChart.Point, from first: Day?, until last: Day?) -> String {
        let day = point.from ?? point.to
        let isPlain = first.map { first in last.map { first.days(to: $0) < 365 } ?? true } ?? false
        return when.shortDay(day, now: (isPlain ? day : last).flatMap(when.date) ?? .distantPast)
    }

    private func title(_ point: RunChart.Point) -> String {
        point.from.map { when.span($0, point.to) } ?? when.fullDay(point.to)
    }

    private func percent(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(1)).locale(when.locale)) }

    func chartRows(_ reply: RunChart.Reply) -> [Row] {
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        let lines = shown(reply), isShare = showsShares(reply)
        if isDivided {
            guard !lines.isEmpty, let total = reply.totals.first else { return [] }
            return lines.enumerated().map { index, line in
                var account: Guid?
                if case .account(let id) = line.kind { account = id }
                var row = Row(id: index, title: name(of: line), depth: 0, amounts: [text(line.amounts[0])], account: account, isHeading: false, isTotal: false)
                row.balance = line.shares.first.map(percent) ?? ""
                return row
            } + [Row(id: lines.count, title: say("Total"), depth: 0, amounts: [text(total)], account: nil, isHeading: false, isTotal: true)]
        }
        guard !lines.isEmpty else { return [] }
        func plain(_ title: String, _ amount: String, isTotal: Bool = false, _ index: Int) -> Row {
            Row(id: index, title: title, depth: 0, amounts: [amount], account: nil, isHeading: false, isTotal: isTotal)
        }
        if chartView == .weekdays {
            guard let line = lines.first, line.amounts.count == 7, let total = reply.totals.first else { return [] }
            return when.weekdays.enumerated().map { plain($0.element.name, text(line.amounts[$0.element.index]), $0.offset) } + [plain(say("Total"), text(total), isTotal: true, 7)]
        }
        let rows = reply.points.enumerated().map { index, point in
            let hasTotal = hasNet ? chart.hasNet : true
            var row = Row(
                id: index, title: title(point), depth: 0, amounts: [hasTotal ? text(reply.totals[index]) : ""], account: nil, isHeading: false, isTotal: false)
            // One line alone is the total, and said already.
            row.parts = (lines.count > 1 || !hasTotal ? lines.filter { ![.net, .average, .balance, .reserve, .goal].contains($0.kind) } : []).map { line in
                Part(title: name(of: line), amount: isShare ? percent(line.shares[index]) : text(line.amounts[index]))
            }
            return row
        }
        if report == .balanceForecast {
            // Only the days on which something happens.
            return rows.enumerated().filter { index, _ in index == 0 || reply.totals[index] != reply.totals[index - 1] }.map(\.element)
        }
        guard report == .cashFlowChart else { return rows }
        var last = plain(say("Total"), chart.hasNet ? sum(reply.totals).map(text) ?? "" : "", isTotal: true, rows.count)
        last.parts = lines.filter { $0.kind != .net }.map { Part(title: name(of: $0), amount: sum($0.amounts).map(text) ?? "") }
        return rows + [last]
    }

    private func sum(_ amounts: [Amount]) -> Amount? {
        guard let sum = try? amounts.map({ try Money.parseExact($0.rawValue) }).reduce(.zero, Money.add) else { return nil }
        return (try? sum.written()).flatMap(Amount.init)
    }

    // MARK: To take away

    /// The names, and then a line for each day or account.
    private func table(_ reply: RunChart.Reply, day: (Day) -> String, amount: (Amount) -> String, share: (Double) -> String) -> [[String]] {
        let lines = shown(reply), isShare = showsShares(reply)
        if isDivided {
            return [[say("Name"), say("Amount"), say("Share", about: "percent of the whole")]]
                + lines.map { [name(of: $0), amount($0.amounts[0]), $0.shares.first.map(share) ?? ""] }
                + (reply.totals.first.map { [[say("Total"), amount($0), ""]] } ?? [])
        }
        if chartView == .weekdays {
            return [[say("Day"), say("Amount")]] + (lines.first.map { line in when.weekdays.map { [$0.name, amount(line.amounts[$0.index])] } } ?? [])
        }
        let hasTotal = isOfAccounts && lines.count > 1
        let head = (isFlow ? [say("From"), say("To")] : [say("Day")]) + lines.map(name) + (hasTotal ? [say("Total")] : [])
        return [head] + reply.points.enumerated().map { index, point in
            (isFlow ? [point.from.map(day) ?? "", day(point.to)] : [day(point.to)])
                + lines.map { isShare ? share($0.shares[index]) : amount($0.amounts[index]) } + (hasTotal ? [amount(reply.totals[index])] : [])
        }
    }

    func chartCsv(_ reply: RunChart.Reply) -> String {
        // A share is a plain number too, so that a spreadsheet can count it.
        let words = isFlow && chartView == .overTime ? 2 : 1
        let lines = table(reply, day: { $0.rawValue }, amount: { $0.rawValue }, share: { String((($0 * 10_000).rounded()) / 10_000) })
        return lines.enumerated().map { index, line in
            line.enumerated().map { index == 0 || $0.offset < words ? Self.field($0.element) : $0.element }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }

    func chartTable(_ reply: RunChart.Reply) -> (html: String, columns: Int) {
        let words = isFlow && chartView == .overTime ? 2 : 1
        let lines = table(reply, day: when.fullDay, amount: { AmountText.text($0, currency: reply.currency) }, share: percent)
        func row(_ line: [String], _ tag: String, _ style: String) -> String {
            "<tr" + style + ">" + line.enumerated().map { "<\(tag)\($0.offset < words ? "" : " class=\"n\"")>\(PrintedPage.safe($0.element))</\(tag)>" }.joined() + "</tr>"
        }
        let body = lines.dropFirst().enumerated().map { row($0.element, "td", isDivided && $0.offset == lines.count - 2 ? " class=\"t\"" : "") }.joined()
        return ("<table>" + row(lines[0], "th", "") + body + "</table>", lines[0].count)
    }
}
