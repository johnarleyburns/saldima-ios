// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Reports about a budget: what was planned beside what happened.
extension ReportModel {
    public var budgets: [BudgetCard] { planned?.budgets ?? [] }
    /// The one that is shown.
    public var budget: BudgetCard? { planned?.budget }

    /// The planned balance sheet is of the whole budget, and the flow of one period.
    public var hasPeriods: Bool { report != .budgetBalance }
    public var hasRange: Bool { hasPeriods && report != .budgetFlow }

    public func chooseBudget(_ id: Guid) {
        (budgeting.budget, budgeting.first, budgeting.last) = (id, nil, nil)
    }

    public var firstPeriod: Int {
        get { budgeting.first ?? planned?.first ?? 0 }
        set {
            let last = lastPeriod
            (budgeting.first, budgeting.last) = (newValue, max(newValue, last))
        }
    }

    public var lastPeriod: Int {
        get { budgeting.last ?? planned?.last ?? 0 }
        set {
            let first = firstPeriod
            (budgeting.first, budgeting.last) = (min(first, newValue), newValue)
        }
    }

    public func title(ofPeriod index: Int) -> String {
        guard let budget, budget.periods.indices.contains(index) else { return "" }
        return when.span(budget.periods[index].from, budget.periods[index].to)
    }

    var budgetCovers: String {
        guard let planned, let budget else { return "" }
        let first = title(ofPeriod: planned.first), last = title(ofPeriod: planned.last)
        return budget.name + " \u{B7} " + (planned.first == planned.last ? first : "\(first) \u{2013} \(last)")
    }

    var noBudget: String? { planned != nil && budget == nil ? say("There is no budget yet. Make one under Budget in Settings.") : nil }

    private func name(_ line: RunBudget.Line) -> String {
        line.account == nil ? report == .budgetChart ? Self.title(of: line.part) : say("Total: \(Self.title(of: line.part))") : line.name
    }

    func budgetRows(_ reply: RunBudget.Reply) -> [Row] {
        func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply.currency) }
        if report == .budgetChart {
            guard let line = reply.lines.first else { return [] }
            return line.cells.enumerated().map { index, cell in
                var row = Row(
                    id: index, title: title(ofPeriod: reply.first + index), depth: 0, amounts: [text(cell.happened)], account: nil, isHeading: false, isTotal: false)
                row.parts = [Part(title: say("Planned"), amount: text(cell.planned)), Part(title: say("Difference"), amount: text(cell.difference))]
                return row
            }
        }
        return reply.lines.enumerated().map { index, line in
            var row = Row(
                id: index, title: name(line), depth: line.depth, amounts: [text(line.total.happened)], account: line.account, isHeading: false, isTotal: line.account == nil)
            row.parts = [Part(title: say("Planned"), amount: text(line.total.planned)), Part(title: say("Difference"), amount: text(line.total.difference))]
            for (cell, title) in [(line.before, say("In it from earlier periods")), (line.after, say("In it from later periods"))] {
                if let cell { row.parts.append(Part(title: title, amount: say("\(text(cell.happened)) of \(text(cell.planned))"))) }
            }
            row.detail = line.notes.joined(separator: " \u{B7} ")
            return row
        }
    }

    var budgetPicture: Picture? {
        guard report == .budgetChart, let planned, let line = planned.lines.first else { return nil }
        func values(_ amount: (RunBudget.Cell) -> Amount) -> [Double] { line.cells.map { Double(amount($0).rawValue) ?? 0 } }
        return Picture(
            kind: chart.look == .line ? .line : .bars, labels: line.cells.indices.map { short(planned.first + $0) },
            series: [
                .init(id: 0, name: say("Planned"), colour: .rest, values: values(\.planned)), .init(id: 1, name: say("Happened"), colour: .one(0), values: values(\.happened)),
            ], isShare: false)
    }

    private func short(_ period: Int) -> String {
        guard let budget, budget.periods.indices.contains(period), let date = when.date(of: budget.periods[period].from) else { return "" }
        return when.shortDay(budget.periods[period].from, now: date)
    }

    // MARK: To take away

    /// Every period by itself, which is more than a phone has room for.
    private func table(_ reply: RunBudget.Reply, amount: (Amount) -> String) -> [[String]] {
        let words = [say("Planned"), say("Happened"), say("Difference")]
        func cells(_ cell: RunBudget.Cell) -> [String] { [amount(cell.planned), amount(cell.happened), amount(cell.difference)] }
        var lines: [[String]] = []
        if report == .budgetChart {
            lines.append([say("Period")] + words)
            for (index, cell) in (reply.lines.first?.cells ?? []).enumerated() { lines.append([title(ofPeriod: reply.first + index)] + cells(cell)) }
            return lines
        }
        let hasBefore = reply.lines.contains { $0.before != nil }, hasAfter = reply.lines.contains { $0.after != nil }, hasPeriods = reply.last > reply.first || hasBefore || hasAfter
        var head = [say("Name")]
        if hasBefore { head += words.map { say("Before: \($0)") } }
        if hasPeriods {
            for period in reply.first...reply.last { head += words.map { "\(title(ofPeriod: period)), \($0)" } }
        }
        if hasAfter { head += words.map { say("After: \($0)") } }
        lines.append(head + words.map { hasPeriods ? say("Total: \($0)") : $0 })
        for line in reply.lines {
            var row = [name(line)]
            if hasPeriods { for cell in [line.before].compactMap(\.self) + line.cells + [line.after].compactMap(\.self) { row += cells(cell) } }
            lines.append(row + cells(line.total))
        }
        return lines
    }

    func budgetCsv(_ reply: RunBudget.Reply) -> String {
        table(reply, amount: \.rawValue).enumerated().map { index, line in
            line.enumerated().map { index == 0 || $0.offset == 0 ? Self.field($0.element) : $0.element }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }

    /// On paper it is the sum of the periods, as on the screen.
    func budgetTable(_ reply: RunBudget.Reply) -> String {
        func row(_ cells: [String], _ tag: String, isTotal: Bool = false) -> String {
            "<tr" + (isTotal ? " class=\"t\"" : "") + ">" + cells.enumerated().map { "<\(tag)\($0.offset == 0 ? "" : " class=\"n\"")>\(PrintedPage.safe($0.element))</\(tag)>" }.joined() + "</tr>"
        }
        let head = [report == .budgetChart ? say("Period") : say("Name"), say("Happened"), say("Planned"), say("Difference")]
        return "<table>" + row(head, "th") + budgetRows(reply).map { one in row([one.title] + one.amounts + one.parts.map(\.amount), "td", isTotal: one.isTotal) }.joined() + "</table>"
    }
}
