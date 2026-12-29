// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// The numbers from which GnuCash 5.16 draws its average balances, its cash flow in bars and its days of the week, from
/// scripts/flow-answers.py.
@Suite("Balances and flows over time")
struct FlowReportTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func dollars(_ money: Money) throws -> String {
        let text = try money.formatted(fraction: 100), isNegative = text.hasPrefix("-"), parts = (isNegative ? text.dropFirst() : text[...]).split(separator: ".")
        var whole = String(parts[0]), groups: [String] = []
        while whole.count > 3 {
            groups.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(3)
        }
        return (isNegative ? "-$" : "$") + ([whole] + groups).joined(separator: ",") + "." + parts[1]
    }

    private func short(_ day: String) -> String {
        let parts = day.split(separator: "-")
        return "\(parts[1])/\(parts[2])/\(parts[0].suffix(2))"
    }

    @Test("each number is what GnuCash draws, with every option", arguments: ["reports", "ledger", "currency"])
    func numbers(file: String) async throws {
        let cases = try JSONDecoder().decode([ChartReportTests.Case].self, from: Data(contentsOf: Self.root.appendingPathComponent(file == "currency" ? "Fixtures/answers/currency-flows.json" : "Fixtures/answers/flows.json"))).filter { $0.book == file }
        #expect(cases.count > (file == "currency" ? 90 : 170))
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(file)-desktop.gnucash"))
        let book = try await store.reportBook()
        await store.close()
        let ids = Dictionary(uniqueKeysWithValues: book.paths(separator: ".").map { (String($0.value.split(separator: ".").last ?? ""), $0.key) })
        var wrong = 0
        for one in cases {
            let from = try #require(one.text("General/Start Date")), to = try #require(one.text("General/End Date")), step = one.step("General/Step Size") ?? .month
            let prices = ["pricedb-latest": PriceSource.latest, "average-cost": .averageCost, "weighted-average": .weighted][one.text("General/Price Source") ?? ""] ?? .nearest
            var chosen: Set<Guid>?
            if case .names(let names) = one.options["Accounts/Accounts"] { chosen = Set(names.compactMap { ids[$0] }) }
            if one.report != "Cash Flow Barchart", one.flag("Accounts/Include Sub-Accounts", true) { chosen = chosen.map(book.withChildren) }
            let mine: [[ChartReportTests.Cell]]
            switch one.report {
            case "Average Balance":
                let periods = try book.averageBalances(
                    of: #require(chosen), from: from, to: to, step, leavesOutInner: one.flag("Accounts/Exclude transactions between selected accounts", false), prices)
                var rows = [["Period start", "Period end", "Average", "Maximum", "Minimum", "Gain", "Loss", "Profit"]]
                for period in periods {
                    let profit = try Money.subtract(period.gained, period.lost)
                    let amounts: [Money] = [period.average, period.highest, period.lowest, period.gained, period.lost, profit]
                    rows.append([short(period.from), short(period.to)] + (try amounts.map(dollars)))
                }
                mine = rows.map { $0.map { .text($0) } }
            case "Cash Flow Barchart":
                let chart = try book.cashFlowOverTime(of: #require(chosen), from: from, to: to, step, prices)
                let names: [(ChartData.Name, String)] = [(.moneyIn, "Money In"), (.moneyOut, "Money Out"), (.net, "Net Flow")]
                let shown = names.filter { one.flag("Display/Show \($0.1)", true) }, series = shown.compactMap { name in chart.series.first { $0.name == name.0 } }
                var rows: [[String]] = []
                if !chart.points.isEmpty {
                    rows.append(["Date"] + shown.map(\.1))
                    for (index, point) in chart.points.enumerated() { rows.append([short(point.from ?? "")] + (try series.map { try dollars($0.amounts[index]) })) }
                    rows.append(["Total"] + (try series.map { try dollars($0.amounts.reduce(.zero, Money.add)) }))
                }
                mine = rows.map { $0.map { .text($0) } }
            default:
                let isIncome = one.report.hasPrefix("Income"), sums = try book.weekdays(isIncome ? .income : .expenses, of: chosen, from: from, to: to, prices)
                let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
                // GnuCash draws income as negative, and leaves out a day without any.
                mine = try zip(days, sums).filter { $0.1.num != 0 }.map { day, sum in
                    let sum = isIncome ? sum.negated() : sum
                    return [
                        .text(day + (one.flag("Display/Show Totals", true) ? " - " + (try dollars(sum)) : "")), .number(try #require(Double(sum.formatted(fraction: 100)))),
                    ]
                }
            }
            // Each gain is rounded by itself there, and together here.
            func cents(_ cell: ChartReportTests.Cell) -> Int? { if case .text(let text) = cell, text.contains(".") { Int(text.filter { $0.isNumber || $0 == "-" }) } else { nil } }
            func isSame(_ one: [ChartReportTests.Cell], _ other: [ChartReportTests.Cell]) -> Bool {
                one.count == other.count && zip(one, other).allSatisfy { mine, right in
                    mine == right || file == "currency" && cents(mine).flatMap { mine in cents(right).map { abs(mine - $0) <= 1 } } == true
                }
            }
            if mine.count != one.rows.count || !zip(mine, one.rows).allSatisfy(isSame) {
                wrong += 1
                let place = zip(mine, one.rows).first { !isSame($0, $1) }
                if wrong <= 6 { Issue.record("\(one.report) \(one.options)\n\(mine.count) of \(one.rows.count)\nmine  \(place?.0 ?? [])\nright \(place?.1 ?? [])") }
            }
        }
        #expect(wrong == 0)
    }
}
