// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On the book that GnuCash drew its own charts of. It is June 16, 2027.
@MainActor
@Suite("Charts on the screen, on paper and as a table")
struct ReportModelChartTests {
    private let phone = Phone()

    private func model(_ report: ReportName, _ change: (inout ChartChoices) -> Void = { _ in }) async throws -> ReportModel {
        if phone.books.open == nil {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Fixtures/books/reports-desktop.gnucash")
            _ = try await phone.books.add(Data(contentsOf: url), named: "Reports.gnucash", clock: phone.clock, ids: phone.ids)
        }
        let model = ReportModel(report, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        change(&model.chart)
        await model.load()
        #expect(model.trouble == nil)
        return model
    }

    private func text(_ model: ReportModel) -> [String] {
        model.rows.map { row in ([row.title] + row.amounts + row.parts.map { "\($0.title) \($0.amount)" }).joined(separator: " | ") }
    }

    @Test("net worth, with debts drawn upwards and counted downwards")
    func netWorth() async throws {
        let model = try await model(.netWorth) { $0.step = .quarter }
        #expect(model.title == "Net worth" && !model.isOfOneDay && model.isChanged)
        #expect(text(model).first == "Jan 1, 2026 | $5,655.40 | Assets $5,700.50 | Liabilities \u{2212}$45.10" && text(model).last?.hasPrefix("Dec 31, 2026 | $6,236.38") == true)
        let picture = try #require(model.picture)
        #expect(picture.kind == .bars && picture.labels == ["Jan 1", "Apr 1", "Jul 1", "Oct 1", "Dec 31"] && !picture.isShare)
        #expect(picture.series.map(\.name) == ["Assets", "Liabilities", "Net worth"] && picture.series.map(\.colour) == [.good, .bad, .one(0)])
        #expect(picture.series[1].values == [45.1, 2045.1, 2095.1, 1965.1, 1965.1])
        #expect(try await self.model(.netWorth) { $0.look = .line }.picture?.kind == .line)
        let net = try await self.model(.netWorth) { ($0.step, $0.hasBoth) = (.year, false) }
        #expect(net.picture?.series.count == 1 && text(net) == ["Jan 1, 2026 | $5,655.40", "Dec 31, 2026 | $6,236.38"])
        let both = try await self.model(.netWorth) { ($0.step, $0.hasNet) = (.year, false) }
        #expect(text(both).last == "Dec 31, 2026 |  | Assets $8,201.48 | Liabilities \u{2212}$1,965.10")
        #expect(try await self.model(.netWorth) { ($0.hasBoth, $0.hasNet) = (false, false) }.picture == nil)
    }

    @Test("a month and a year have their names, another time its days")
    func flows() async throws {
        let months = try await model(.incomeAndExpenses)
        #expect(months.rows.count == 12 && text(months)[1] == "February 2026 | $900.00 | Income $900.00 | Expenses $0.00")
        #expect(try await text(model(.incomeAndExpenses) { $0.step = .year }) == ["2026 | $790.98 | Income $1,931.23 | Expenses \u{2212}$1,140.25"])
        #expect(try await text(model(.incomeAndExpenses) { $0.step = .halfYear }).first?.hasPrefix("Jan 1, 2026 to Jun 30, 2026 | ") == true)
    }

    @Test("accounts over time: put together, as percent, for each month")
    func overTime() async throws {
        let model = try await model(.expenseChart) { $0.step = .halfYear }
        #expect(text(model) == [
            "Jan 1, 2026 to Jun 30, 2026 | $1,000.25 | Rent $900.00 | Auto $100.25", "Jul 1, 2026 to Dec 31, 2026 | $140.00 | Rent $120.00 | Auto $20.00",
        ])
        #expect(model.picture?.kind == .stackedBars)
        #expect(try await self.model(.expenseChart) { $0.isStacked = false }.picture?.kind == .bars)
        let shares = try await self.model(.expenseChart) { ($0.step, $0.hasShares) = (.halfYear, true) }
        #expect(text(shares).last == "Jul 1, 2026 to Dec 31, 2026 | $140.00 | Rent 85.7% | Auto 14.3%" && shares.picture?.isShare == true && shares.caveat == nil)
        let average = try await self.model(.expenseChart) { ($0.step, $0.average) = (.year, .month) }
        #expect(text(average) == ["2026 | $95.02 | Rent $85.00 | Auto $10.02"])
        let few = try await self.model(.incomeChart) { ($0.step, $0.levels, $0.maximum, $0.hasLongNames) = (.year, nil, 2, true) }
        #expect(text(few) == ["2026 | $1,931.23 | Income:Sales:Online $1,000.00 | Other $931.23"] && few.picture?.series.last?.colour == .rest)
        #expect(try await text(self.model(.assetChart)).last == "Dec 31, 2026 | $8,201.48")
    }

    @Test("a negative part leaves no whole, and it says so")
    func negative() async throws {
        let model = try await model(.liabilityChart) { $0.hasShares = true }
        #expect(model.caveat == "With a negative amount there is no whole to divide, so these are amounts." && model.picture?.isShare == false)
        #expect(text(model).last == "Dec 31, 2026 | $1,965.10 | Loan $2,120.00 | Card \u{2212}$154.90")
    }

    @Test("how the whole is divided, each account to open")
    func divided() async throws {
        let model = try await model(.assetChart) { ($0.view, $0.levels) = (.divided, 3) }
        #expect(model.isOfOneDay && model.covers == "Dec 31, 2026" && model.picture?.kind == .ring)
        #expect(text(model) == ["Bank | $8,121.73", "Cash | $79.75", "Total | $8,201.48"] && model.rows.map(\.balance) == ["99.0%", "1.0%", ""])
        #expect(model.rows[0].account != nil && model.rows[2].isTotal)
        #expect(try await !self.model(.expenseChart) { $0.view = .divided }.isOfOneDay)
        model.resetOptions()
        #expect(!model.isChanged && !model.isOfOneDay)
    }

    @Test("a table for a spreadsheet, and one for paper")
    func tables() async throws {
        let model = try await model(.expenseChart) { $0.step = .halfYear }
        #expect(model.csv == "From,To,Rent,Auto,Total\n2026-01-01,2026-06-30,900.00,100.25,1000.25\n2026-07-01,2026-12-31,120.00,20.00,140.00\n")
        #expect(model.html().contains("<td class=\"n\">$1,000.25</td>") && model.html().contains("<th class=\"n\">Rent</th>"))
        let ring = try await self.model(.assetChart) { ($0.view, $0.levels) = (.divided, 3) }
        #expect(ring.csv == "Name,Amount,Share\nBank,8121.73,0.9903\nCash,79.75,0.0097\nTotal,8201.48,\n" && ring.html().contains("class=\"t\""))
        #expect(try await self.model(.netWorth) { $0.step = .year }.csv.hasPrefix("Day,Assets,Liabilities,Net worth\n2026-01-01,5700.50,-45.10,5655.40\n"))
    }

    @Test("cash flow: what came, what went, and all of it together")
    func cashFlow() async throws {
        let model = try await model(.cashFlowChart) { $0.step = .halfYear }
        #expect(text(model).last == "Total | $2,500.98 | Money in $4,031.23 | Money out $1,530.25" && model.rows.last?.isTotal == true && model.rows.count == 3)
        #expect(model.picture?.series.map(\.name) == ["Money in", "Money out", "Difference"] && model.picture?.kind == .bars)
        let out = try await self.model(.cashFlowChart) { ($0.step, $0.hasNet) = (.year, false) }
        #expect(out.rows.first?.amounts == [""] && out.rows.first?.parts.count == 2 && out.csv.hasPrefix("From,To,Money in,Money out\n"))
    }

    @Test("an average balance has its highest, its lowest and its turnover below it")
    func average() async throws {
        _ = try await self.model(.netWorth)
        let bank = try #require(try await phone.tools.call(GetOverview()).accounts.first { $0.name == "Bank" }?.id)
        let model = try await model(.averageBalance) { $0.accounts = [bank] }
        #expect(text(model)[1] == "February 2026 | $7,964.79 | Highest $8,600.50 | Lowest $5,700.50 | Money in $2,900.00 | Money out $0.00")
        #expect(model.picture?.series.map(\.name) == ["Average"] && model.picture?.series[0].values.count == 12)
        #expect(try await text(self.model(.averageBalance) { ($0.accounts, $0.includesChildren) = ([bank], false) }) != text(model))
        #expect(try await text(self.model(.averageBalance) { $0.step = .year })[0].hasPrefix("2026 | $5,876.64 | Highest $6,555.40"))
        let inner = try await self.model(.averageBalance) { ($0.accounts, $0.leavesOutInner) = ([bank], true) }
        #expect(text(inner)[8].hasSuffix("Money in $40.00 | Money out $0.00") && text(model)[8].hasSuffix("Money in $440.00 | Money out $400.00"))
        #expect(model.csv.hasPrefix("From,To,Average,Highest,Lowest,Money in,Money out\n2026-01-01,2026-01-31,5700.50,"))
    }

    @Test("income and expenses by the day of the week, in this person's order")
    func weekdays() async throws {
        let model = try await model(.expenseChart) { $0.view = .weekdays }
        #expect(text(model) == [
            "Sunday | $850.00", "Monday | $180.25", "Tuesday | $50.00", "Wednesday | \u{2212}$10.00", "Thursday | $70.00", "Friday | $0.00", "Saturday | $0.00",
            "Total | $1,140.25",
        ])
        #expect(model.picture?.labels.first == "Sun" && model.picture?.series[0].values == [850, 180.25, 50, -10, 70, 0, 0] && !model.isOfOneDay)
        #expect(model.csv.hasPrefix("Day,Amount\nSunday,850.00\n"))
        #expect(try await text(self.model(.incomeChart) { $0.view = .weekdays })[1] == "Monday | $1,000.00")
        // A balance has no days of the week.
        #expect(try await self.model(.assetChart) { $0.view = .weekdays }.chartView == .overTime)
    }

    @Test("tomorrow's balance, with everything that is scheduled")
    func forecast() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/schedule-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Plans.gnucash", clock: phone.clock, ids: phone.ids)
        let model = ReportModel(.balanceForecast, tools: phone.tools, clock: phone.clock, when: phone.when)
        #expect(model.periods == [.nextMonth, .nextQuarter, .nextYear, .custom] && model.covers == "Jun 16, 2027 to Sep 16, 2027" && !model.isChanged)
        await model.load()
        #expect(model.picture?.kind == .line && model.picture?.labels.count == 93 && model.rows.count < 60 && model.rows.first?.title == "Jun 16, 2027")
        model.choose(.custom)
        (model.pickedTo, model.pickedFrom) = (try #require(phone.when.date(of: Day("2026-12-31")!)), try #require(phone.when.date(of: Day("2026-07-01")!)))
        (model.chart.step, model.chart.hasLowest, model.chart.reserve, model.chart.goal) = (.month, true, Amount("500.00"), Amount("250.00"))
        await model.load()
        #expect(model.picture?.labels.first == "Jul 31")
        // GnuCash 5.16 says $11,719.53 for July, as it counts what is planned for the first day twice: rent and power.
        #expect(text(model).first == "Jul 31, 2026 | $12,931.87 | Lowest $12,931.87" && text(model).last?.hasPrefix("Dec 31, 2026 | $17,501.62") == true)
        #expect(model.picture?.series.map(\.name) == ["Balance", "Lowest", "Reserve", "Goal"] && model.picture?.series.last?.values.first == 750)
        #expect(model.isChanged && model.csv.hasPrefix("Day,Balance,Lowest,Reserve,Goal\n2026-07-31,12931.87,"))
        model.resetOptions()
        #expect(!model.isChanged && model.chart.step == .day)

        let summary = ReportModel(.plannedSummary, tools: phone.tools, clock: phone.clock, when: phone.when)
        summary.choose(.custom)
        (summary.pickedTo, summary.pickedFrom) = (try #require(phone.when.date(of: Day("2026-06-30")!)), try #require(phone.when.date(of: Day("2026-03-15")!)))
        await summary.load()
        #expect(["Bank | $3,870.67", "Savings | $275.00", "Salary | $8,400.00", "Rent | $3,620.00"].allSatisfy(text(summary).contains))
    }

    @Test("with nothing there is nothing to draw")
    func empty() async throws {
        let model = try await model(.incomeChart)
        model.choose(.thisYear)
        await model.load()
        #expect(model.picture == nil && model.rows.isEmpty && model.nothingToDraw == "There is nothing to draw in this time.")
    }
}
