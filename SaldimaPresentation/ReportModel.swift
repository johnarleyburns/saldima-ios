// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// One report, with its days and its choices.
@MainActor
@Observable
public final class ReportModel {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let depth: Int
        /// Empty for a blank.
        public let amounts: [String]
        /// It opens.
        public let account: Guid?
        public let isHeading: Bool
        public let isTotal: Bool
    }

    public let report: ReportName
    public private(set) var trouble: LoadTrouble?
    public private(set) var period = StatementPeriod.thisYear
    public var choices = ReportChoices()
    private var custom: (from: Day, to: Day)
    private var reply: RunReport.Reply?
    private var turn = 0
    private let tools: any ToolCaller
    private let clock: any Clock
    private let when: WhenText

    public init(_ report: ReportName, tools: any ToolCaller, clock: any Clock, when: WhenText) {
        self.report = report
        self.tools = tools
        self.clock = clock
        self.when = when
        let today = when.dayOf(clock.now())
        custom = StatementPeriod.thisYear.days(today: today) ?? (today, today)
    }

    // MARK: Names

    public static func title(of report: ReportName) -> String {
        switch report {
        case .balanceSheet: say("Balance sheet")
        case .accountSummary: say("Account summary")
        case .trialBalance: say("Trial balance")
        case .incomeStatement: say("Income statement")
        case .profitAndLoss: say("Profit and loss")
        }
    }

    /// In GnuCash's groups.
    public static var groups: [(title: String, reports: [ReportName])] {
        [
            (say("Assets and liabilities"), [.balanceSheet, .accountSummary, .trialBalance]),
            (say("Income and expenses"), [.incomeStatement, .profitAndLoss]),
        ]
    }

    public static func title(of part: StatementPart) -> String {
        switch part {
        case .assets: say("Assets")
        case .liabilities: say("Liabilities")
        case .equity: say("Equity")
        case .income: say("Income")
        case .expenses: say("Expenses")
        }
    }

    private static func total(of part: StatementPart) -> String {
        switch part {
        case .assets: say("Total assets")
        case .liabilities: say("Total liabilities")
        case .equity: say("Total equity")
        case .income: say("Total income")
        case .expenses: say("Total expenses")
        }
    }

    public var title: String { Self.title(of: report) }

    // MARK: Days

    public var isOfOneDay: Bool { report == .balanceSheet || report == .accountSummary }

    public var periods: [StatementPeriod] { isOfOneDay ? [.thisYear, .lastMonth, .lastQuarter, .lastYear, .custom] : StatementPeriod.allCases }

    public func name(of period: StatementPeriod) -> String { StatementModel.name(of: period, isOfOneDay: isOfOneDay) }

    private var days: (from: Day, to: Day) { period.days(today: when.dayOf(clock.now())) ?? custom }

    public var covers: String { isOfOneDay ? when.fullDay(days.to) : say("\(when.fullDay(days.from)) to \(when.fullDay(days.to))") }

    public func choose(_ period: StatementPeriod) {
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

    // MARK: What it says

    /// When this changes, it is time to load again.
    public var question: RunReport { RunReport(report, from: days.from, to: days.to, choices: choices) }

    public func load() async {
        turn += 1
        let turn = turn
        do {
            let new = try await tools.call(question)
            guard turn == self.turn else { return }
            (reply, trouble) = (new, nil)
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) { (reply, trouble) = (nil, found) }
        }
    }

    public var isKnown: Bool { reply != nil }
    public var isChanged: Bool { choices != ReportChoices() }

    public var caveat: String? {
        reply?.complete == false ? say("Some foreign balances have no exchange rate and are not counted.") : nil
    }

    /// Of the amounts, when there are more than one.
    public var columns: [String] { [] }

    public var rows: [Row] { [] }

    // MARK: To take away

    /// Numbers without a currency sign, so that any spreadsheet can count them.
    public var csv: String { "" }

    static func field(_ text: String) -> String { text }

    public func html(isRightToLeft: Bool = false) -> String { "" }
}
