// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The days a report covers, picked by name. All of it is counting on the
/// calendar, so no time zone can shift it.
public enum StatementPeriod: String, CaseIterable, Identifiable, Sendable {
    case thisMonth, lastMonth, thisQuarter, lastQuarter, thisYear, lastYear, custom
    /// For a forecast. These begin today.
    case nextMonth, nextQuarter, nextYear
    /// What a payment of the American estimated taxes is for: January to March, April and May, June to August, September to December.
    case estimateOne, estimateTwo, estimateThree, estimateFour

    static let past: [Self] = [.thisMonth, .lastMonth, .thisQuarter, .lastQuarter, .thisYear, .lastYear, .custom]
    static let taxes: [Self] = [.thisYear, .lastYear, .estimateOne, .estimateTwo, .estimateThree, .estimateFour, .custom]
    static let future: [Self] = [.nextMonth, .nextQuarter, .nextYear, .custom]

    public var id: Self { self }

    /// Nil for days that are picked one by one.
    func days(today: Day) -> (from: Day, to: Day)? {
        let parts = today.rawValue.split(separator: "-").compactMap { Int($0) }
        let (year, month) = (parts[0], parts[1])
        // Months counted from year 0, so that January less one is December.
        func span(_ first: Int, _ count: Int) -> (from: Day, to: Day)? {
            let last = first + count - 1
            let (lastYear, lastMonth) = (last / 12, last % 12 + 1)
            let isLeap = lastYear % 4 == 0 && (lastYear % 100 != 0 || lastYear % 400 == 0)
            let length = [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][lastMonth - 1]
            guard let from = Day(Self.text(first / 12, first % 12 + 1, 1)), let to = Day(Self.text(lastYear, lastMonth, length))
            else { return nil }
            return (from, to)
        }
        let now = year * 12 + month - 1
        // To the day before the same one, or to the end of a shorter month.
        func ahead(_ count: Int) -> (from: Day, to: Day)? {
            guard let end = span(now + count, 1)?.to else { return nil }
            return Day(Self.text((now + count) / 12, (now + count) % 12 + 1, parts[2])).map { (today, min($0, end)) }
        }
        switch self {
        case .nextMonth: return ahead(1)
        case .nextQuarter: return ahead(3)
        case .nextYear: return ahead(12)
        default: break
        }
        // The last ones that have begun.
        func estimate(_ first: Int, _ count: Int) -> (from: Day, to: Day)? { span((month > first ? year : year - 1) * 12 + first, count) }
        let found: (from: Day, to: Day)? = switch self {
        case .estimateOne: estimate(0, 3)
        case .estimateTwo: estimate(3, 2)
        case .estimateThree: estimate(5, 3)
        case .estimateFour: estimate(8, 4)
        case .thisMonth: span(now, 1)
        case .lastMonth: span(now - 1, 1)
        case .thisQuarter: span(now - now % 3, 3)
        case .lastQuarter: span(now - now % 3 - 3, 3)
        case .thisYear: span(year * 12, 12)
        case .lastYear: span((year - 1) * 12, 12)
        case .custom, .nextMonth, .nextQuarter, .nextYear: nil
        }
        // What is still to come is not counted.
        return found.map { ($0.from, min($0.to, today)) }
    }

    private static func text(_ year: Int, _ month: Int, _ day: Int) -> String {
        func digits(_ number: Int, _ count: Int) -> String {
            let text = String(number)
            return String(repeating: "0", count: max(0, count - text.count)) + text
        }
        return "\(digits(year, 4))-\(digits(month, 2))-\(digits(day, 2))"
    }
}

/// A detailed balance sheet or income statement.
@MainActor
@Observable
public final class StatementModel {
    public enum Kind: Hashable, Sendable {
        case balanceSheet, income
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public let title: String
        public let rows: [AccountRow]
        /// What a computer adds to equity by itself.
        public let earnings: OverviewModel.Line?
        public let gains: OverviewModel.Line?
        public let total: OverviewModel.Line

        public var id: String { title }
    }

    public let kind: Kind
    public private(set) var trouble: LoadTrouble?
    public private(set) var period: StatementPeriod
    private var custom: (from: Day, to: Day)
    private var statement: GetStatement.Reply?
    private var turned: Set<Guid> = []
    private var turn = 0
    private let tools: any ToolCaller
    private let clock: any Clock
    private let when: WhenText

    public init(_ kind: Kind, tools: any ToolCaller, clock: any Clock, when: WhenText) {
        self.kind = kind
        self.tools = tools
        self.clock = clock
        self.when = when
        let today = when.dayOf(clock.now())
        period = .thisYear
        custom = StatementPeriod.thisYear.days(today: today) ?? (today, today)
    }

    public var title: String { kind == .balanceSheet ? say("Balance sheet") : say("Income statement") }

    /// A balance sheet is of one day: the last one of the period.
    public var periods: [StatementPeriod] {
        kind == .income ? StatementPeriod.past : [.thisYear, .lastMonth, .lastQuarter, .lastYear, .custom]
    }

    public func name(of period: StatementPeriod) -> String { Self.name(of: period, isOfOneDay: kind == .balanceSheet) }

    static func name(of period: StatementPeriod, isOfOneDay: Bool) -> String {
        switch (period, isOfOneDay) {
        case (.thisMonth, false): say("This month")
        case (.lastMonth, false): say("Last month")
        case (.thisQuarter, false): say("This quarter")
        case (.lastQuarter, false): say("Last quarter")
        case (.thisYear, false): say("This year")
        case (.lastYear, false): say("Last year")
        case (.lastMonth, true): say("End of last month")
        case (.lastQuarter, true): say("End of last quarter")
        case (.lastYear, true): say("End of last year")
        case (.nextMonth, _): say("Next month")
        case (.nextQuarter, _): say("Next 3 months")
        case (.nextYear, _): say("Next 12 months")
        case (.estimateOne, _): say("Estimated tax: January to March")
        case (.estimateTwo, _): say("Estimated tax: April and May")
        case (.estimateThree, _): say("Estimated tax: June to August")
        case (.estimateFour, _): say("Estimated tax: September to December")
        case (.custom, false): say("Other dates")
        case (.custom, true): say("Another day")
        case (_, true): say("Today")
        }
    }

    private var days: (from: Day, to: Day) { period.days(today: when.dayOf(clock.now())) ?? custom }

    /// "Jan 1, 2026 to Dec 25, 2026", or the one day.
    public var covers: String {
        let (from, to) = days
        return kind == .income ? say("\(when.fullDay(from)) to \(when.fullDay(to))") : when.fullDay(to)
    }

    public func choose(_ period: StatementPeriod) {
        // Starts from what is on the screen.
        if period == .custom { custom = days }
        self.period = period
    }

    public var pickedFrom: Date {
        get { when.date(of: custom.from) ?? clock.now() }
        set {
            custom.from = when.dayOf(newValue)
            custom.to = max(custom.to, custom.from)
        }
    }

    public var pickedTo: Date {
        get { when.date(of: custom.to) ?? clock.now() }
        set {
            custom.to = when.dayOf(newValue)
            custom.from = min(custom.from, custom.to)
        }
    }

    /// When this changes, it is time to load again.
    public var question: String { "\(days.from) \(days.to)" }

    public func load() async {
        turn += 1
        let turn = turn, days = days
        do {
            let new = try await tools.call(GetStatement(from: kind == .income ? days.from : nil, to: days.to))
            guard turn == self.turn else { return }
            (statement, trouble) = (new, nil)
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) { (statement, trouble) = (nil, found) }
        }
    }

    public var isKnown: Bool { statement != nil }

    public var sections: [Section] {
        guard let statement else { return [] }
        return statement.sections.map { section in
            let title = Self.title(of: section.group)
            return Section(
                title: title, rows: AccountTree(accounts(section), showsAll: true, turned: turned).rows,
                earnings: section.group == .equity ? statement.earnings.map { line(say("Retained earnings"), $0) } : nil,
                gains: section.group == .equity ? statement.gains.map { line(say("Unrealized gains"), $0) } : nil,
                total: line(Self.total(of: section.group), section.total))
        }
    }

    /// The last lines: what it all comes to.
    public var results: [OverviewModel.Line] {
        guard let statement else { return [] }
        return [
            statement.otherSide.map { line(say("Liabilities and equity"), $0) },
            line(kind == .income ? say("Net profit") : say("Net worth"), statement.net),
        ].compactMap(\.self)
    }

    public var caveat: String? {
        statement?.complete == false ? say("Some foreign balances have no exchange rate and are not counted.") : nil
    }

    public func turn(_ branch: Guid) { turned.formSymmetricDifference([branch]) }

    public func turnAll(open: Bool) {
        turned = Set((statement?.sections ?? []).flatMap { AccountTree.turned(accounts($0), toShow: open) })
    }

    private func line(_ name: String, _ amount: Amount) -> OverviewModel.Line {
        .init(name: name, amount: AmountText.text(amount, currency: statement?.currency ?? "USD"))
    }

    /// As the tree wants them. The amounts are the right way round already.
    private func accounts(_ section: GetStatement.Section) -> [Overview.Account] {
        section.lines.map { line in
            Overview.Account(
                id: line.id, parentId: line.parentId, name: line.name, path: line.name, type: "ASSET",
                currency: statement?.currency ?? "USD", balance: line.balance, total: line.total, creditNormal: false,
                placeholder: line.placeholder, hidden: false, bankLinked: false)
        }
    }

    private static func total(of group: GetStatement.Group) -> String {
        switch group {
        case .assets: say("Total assets")
        case .liabilities: say("Total liabilities")
        case .equity: say("Total equity")
        case .income: say("Total income")
        case .expenses: say("Total expenses")
        }
    }

    private static func title(of group: GetStatement.Group) -> String {
        switch group {
        case .assets: say("Assets")
        case .liabilities: say("Liabilities")
        case .equity: say("Equity")
        case .income: say("Income")
        case .expenses: say("Expenses")
        }
    }
}
