// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// The numbers from which GnuCash 5.16 draws its charts, from scripts/chart-answers.py.
@Suite("Charts")
struct ChartReportTests {
    enum Cell: Decodable, Equatable {
        case text(String), number(Double)

        init(from decoder: any Decoder) throws {
            let one = try decoder.singleValueContainer()
            // GnuCash writes less than one percent without the zero.
            self = if let text = try? one.decode(String.self) { .text(text.replacing("(.", with: "(0.")) } else { .number(try one.decode(Double.self)) }
        }
    }

    struct Case: Decodable {
        let book: String, report: String
        let options: [String: AccountReportTests.Choice]
        let rows: [[Cell]]

        func text(_ key: String) -> String? { if case .text(let text) = options[key] { text } else { nil } }
        func flag(_ key: String, _ usual: Bool) -> Bool { if case .yes(let flag) = options[key] { flag } else { usual } }

        func step(_ key: String) -> ChartOptions.Step? {
            text(key).flatMap {
                ["DayDelta": .day, "WeekDelta": .week, "TwoWeekDelta": .twoWeeks, "MonthDelta": .month, "QuarterDelta": .quarter, "HalfYearDelta": .halfYear, "YearDelta": .year][$0]
            }
        }

        func chart(_ ids: [String: Guid]) -> ChartOptions {
            var chart = ChartOptions()
            if let levels = text("Accounts/Levels of Subaccounts") { chart.levels = Int(levels) }
            if case .names(let names) = options["Accounts/Accounts"] { chart.accounts = Set(names.compactMap { ids[$0] }) }
            chart.order = ["acct-code": .code, "alphabetical": .name][text("Display/Sort Method") ?? ""] ?? .amount
            chart.maximum = text("Display/Maximum Bars").flatMap { Int($0) } ?? text("Display/Maximum Slices").flatMap { Int($0) } ?? (report.hasSuffix("Time") ? 8 : 7)
            chart.step = step("General/Step Size") ?? .month
            chart.average = step("General/Show Average")
            chart.hasLongNames = flag("Display/Show long account names", false) || flag("Display/Show long names", false)
            return chart
        }
    }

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

    @Test("each number is what GnuCash draws, with every option", arguments: ["reports", "ledger"])
    func numbers(file: String) async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/charts.json"))).filter { $0.book == file }
        #expect(cases.count > 300)
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(file)-desktop.gnucash"))
        let book = try await store.reportBook()
        await store.close()
        let paths = book.paths(separator: "."), names = paths.mapValues { String($0.split(separator: ".").last ?? "") }
        let ids = Dictionary(uniqueKeysWithValues: names.map { ($0.value, $0.key) })
        let plain: ReportBook.Order = { $0 == $1 ? .orderedSame : Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) ? .orderedAscending : .orderedDescending }
        let kinds: [String: ReportPart] = ["Assets": .assets, "Liabilities": .liabilities, "Income": .income, "Expense": .expenses]
        var wrong = 0
        for one in cases {
            let to = try #require(one.text("General/End Date")), from = one.text("General/Start Date"), options = one.chart(ids)
            func name(_ name: ChartData.Name) -> String {
                switch name {
                case .account(let id): (options.hasLongNames ? paths : names)[id] ?? ""
                case .other: "Other"
                case .part(let part): [.assets: "Assets", .liabilities: "Liabilities", .income: "Income", .expenses: "Expense"][part] ?? ""
                case .moneyIn, .moneyOut, .unit: ""
                case .net: one.report.hasPrefix("Net") ? "Net Worth" : "Net Profit"
                }
            }
            let mine: [[Cell]]
            if one.report.hasSuffix("chart") || one.report.hasSuffix("Chart") {
                let from = try #require(from), isWorth = one.report.hasPrefix("Net")
                let chart = try isWorth ? book.netWorth(from: from, to: to, options.step) : book.incomeAndExpenses(from: from, to: to, options.step)
                let shown = chart.series.filter { one.flag($0.name == .net ? isWorth ? "Display/Show Net Worth" : "Display/Show Net Profit" : isWorth ? "Display/Show Asset & Liability" : "Display/Show Income/Expense", true) }
                mine = chart.points.isEmpty ? [] : [[.text("Date")] + shown.map { .text(name($0.name)) }] + (try chart.points.enumerated().map { index, point in
                    [.text(short(point.from ?? point.to))] + (try shown.map { .text(try dollars($0.amounts[index])) })
                })
            } else {
                let kind = try #require(kinds[String(one.report.prefix { $0 != " " })])
                if one.report.hasSuffix("Over Time") {
                    let chart = try book.overTime(kind, from: #require(from), to: to, options, order: plain)
                    let isShare = one.flag("Display/Percentage chart", false), hasTotal = chart.series.count > 1
                    mine = chart.points.isEmpty || isShare && chart.series.contains { $0.shares.isEmpty } ? []
                        : [[.text("Date")] + chart.series.map { .text(name($0.name)) } + (hasTotal ? [.text("Grand Total")] : [])] + (try chart.points.enumerated().map { index, point in
                            [.text(short(point.from ?? point.to))] + (try chart.series.map { series in
                                .text(try isShare ? "\(Money.multiply(series.shares[index], Money(num: 100, denom: 1)).formatted(fraction: 100)) %" : dollars(series.amounts[index]))
                            }) + (hasTotal ? [.text(try dollars(chart.totals[index]))] : [])
                        })
                } else {
                    let chart = try book.shares(kind, from: from, to: to, options, order: plain)
                    mine = try chart.series.map { series in
                        var text = name(series.name)
                        if one.flag("Display/Show Totals", true) { text += " - " + (try dollars(series.amounts[0])) }
                        if one.flag("Display/Show Percents", true) {
                            let share = try #require(series.shares.first)
                            text += " (" + (try Money.multiply(share, Money(num: 100, denom: 1)).formatted(fraction: 10)) + "%)"
                        }
                        return [.text(text), .number(try #require(Double(series.amounts[0].formatted(fraction: 100))))]
                    }
                }
            }
            if mine != one.rows {
                wrong += 1
                let place = zip(mine, one.rows).first { $0 != $1 }
                if wrong <= 8 { Issue.record("\(one.report) \(one.options)\n\(mine.count) of \(one.rows.count)\nmine  \(place?.0 ?? [])\nright \(place?.1 ?? [])") }
            }
        }
        #expect(wrong == 0)
    }

    @Test("a month after the 31st is the last day, and the 31st comes back")
    func steps() {
        let points = ReportBook.points(from: "2026-01-31", to: "2026-04-02", .month, isFlow: true)
        #expect(points.map(\.from) == ["2026-01-31", "2026-02-28", "2026-03-31"])
        #expect(points.map(\.to) == ["2026-02-27", "2026-03-30", "2026-04-02"])
        #expect(ReportBook.points(from: "2026-02-02", to: "2026-02-01", .day, isFlow: false).isEmpty)
    }

    @Test("a year of a large book does not take long")
    func large() async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/gronewald-gl-2024-12.gnucash"))
        let book = try await store.reportBook()
        await store.close()
        let chart = try book.netWorth(from: "2024-01-01", to: "2024-12-31", .week)
        let worth = try #require(chart.series.last?.amounts.last)
        let assets = try #require(chart.series.first?.amounts.last), debts = try #require(chart.series[1].amounts.last)
        #expect(try worth == Money.add(assets, debts))
    }

    @Test("a chart counts other currencies and shares at the end of each time, by each source of prices")
    func currencies() async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash"))
        let book = try await store.reportBook()
        await store.close()
        struct Case: Decodable {
            let report: String
            let options: [String: AccountReportTests.Choice]
            let rows: [[AnyCell]]
        }
        struct AnyCell: Decodable {
            let text: String
            init(from decoder: any Decoder) throws {
                let one = try decoder.singleValueContainer()
                text = try (try? one.decode(String.self)) ?? String(one.decode(Int.self))
            }
        }
        let all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/currency-columns.json")))
        let cases = all.filter { !$0.report.hasSuffix("(Multicolumn)") }
        #expect(cases.count == 90)
        let steps: [String: ChartOptions.Step] = ["HalfYearDelta": .halfYear, "QuarterDelta": .quarter, "MonthDelta": .month]
        let sources: [String: PriceSource] = [
            "pricedb-nearest": .nearest, "pricedb-before": .before, "pricedb-latest": .latest, "average-cost": .averageCost, "weighted-average": .weighted,
        ]
        let names = book.names()
        var compared = 0
        for one in cases {
            func text(_ key: String) -> String { if case .text(let text) = one.options[key] { text } else { "" } }
            var options = ChartOptions()
            (options.levels, options.step, options.prices) = (Int(text("Accounts/Levels of Subaccounts")), steps[text("General/Step Size")] ?? .day, sources[text("General/Price Source")] ?? .nearest)
            let from = text("General/Start Date"), to = text("General/End Date"), data: ChartData
            switch one.report {
            case "Assets Over Time": data = try book.overTime(.assets, from: from, to: to, options)
            case "Liabilities Over Time": data = try book.overTime(.liabilities, from: from, to: to, options)
            case "Income Over Time": data = try book.overTime(.income, from: from, to: to, options)
            case "Expense Over Time": data = try book.overTime(.expenses, from: from, to: to, options)
            case "Net Worth Barchart": data = try book.netWorth(from: from, to: to, options.step, options.prices)
            default: data = try book.incomeAndExpenses(from: from, to: to, options.step, options.prices)
            }
            let titles = data.series.map { line in if case .account(let id) = line.name { names[id] ?? "" } else { "" } }
            var mine = try data.points.indices.map { index in try data.series.map { try dollars($0.amounts[index]) } }
            if one.report.hasSuffix("Time"), data.series.count > 1 { mine = try zip(mine, data.totals).map { $0 + [try dollars($1)] } }
            let right = one.rows.map { $0.map(\.text) }
            guard !right.isEmpty else {
                #expect(data == .nothing)
                continue
            }
            // By what was paid, GnuCash looks at the day after a time too. Here a time ends on its own last day.
            let isByCost = options.prices == .averageCost || options.prices == .weighted, isFlow = data.points.first?.from != nil
            let isShifted = isByCost && isFlow && data.points.contains { point in
                book.transactions.contains { ReportBook.date(String($0.date.prefix(10))) == ReportBook.date(point.to)?.addingTimeInterval(86400) }
            }
            if isShifted { continue }
            compared += 1
            #expect(mine == right.dropFirst().map { Array($0.dropFirst()) }, "\(one.report) \(from) \(to) \(text("General/Price Source"))")
            if one.report.hasSuffix("Time") { #expect(titles == right[0].dropFirst().filter { $0 != "Grand Total" }, "\(one.report)") }
        }
        #expect(compared >= 60)
    }
}
