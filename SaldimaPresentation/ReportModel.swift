// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// One report, with its days and its choices.
@MainActor
@Observable
public final class ReportModel {
    public struct Part: Equatable, Sendable {
        public let title: String
        public let amount: String
    }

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
        /// Below the title: the day, the memo and so on.
        public var detail = ""
        /// Below the amount.
        public var balance = ""
        /// Several amounts with their names, below each other.
        public var parts: [Part] = []
        /// It opens too.
        public var transaction: TransactionHeader?
    }

    public let report: ReportName
    public private(set) var trouble: LoadTrouble?
    public private(set) var period: StatementPeriod
    public var choices = ReportChoices() {
        didSet {
            // Side by side an account always says something, and at first what is in it, as GnuCash has it.
            if choices.step != nil, choices.parents == .hidden { choices.parents = .own }
            if (choices.step == nil) != (oldValue.step == nil), choices.parents == oldValue.parents { choices.parents = choices.step == nil ? .own : .total }
        }
    }
    /// Of a report that lists transactions.
    public var ledger: LedgerChoices
    /// Of a report that is drawn.
    public var chart = ChartChoices()
    /// Of a report about one customer, vendor, employee or job.
    public let party: Party?
    public var isAgedByPosting = false
    public var showsTax = false
    /// Of the summary of all customers.
    public var customers = CustomerChoices()
    /// Of the two reports about who owes, and whom is owed.
    public var aging = AgingChoices()
    /// Of the reports about shares.
    public var portfolio = PortfolioChoices()
    /// Of the tax return.
    public var tax = TaxChoices()
    public var lots = LotChoices()
    /// What buying costs is a part of what shares have cost.
    public var capitalizes = true
    /// The word in "Action" that marks what buying or selling has cost.
    public var feeWord = "Fee"
    /// It is about one account, which is chosen first.
    public var isOfOneAccount: Bool { report == .transactionBreakdown || report == .averageCost }
    /// Of a report about a budget.
    public var budgeting = BudgetChoices()
    private let start: LedgerChoices
    private var custom: (from: Day, to: Day)
    private var reply: RunReport.Reply?
    private(set) var listed: RunLedger.Reply?
    private(set) var drawn: RunChart.Reply?
    /// What amounts are typed in for a chart.
    public var chartCurrency: String { drawn?.currency ?? "" }
    private var told: RunParty.Reply?
    private var ranked: RunCustomers.Reply?
    private var aged: RunAging.Reply?
    private(set) var filed: RunTaxReturn.Reply?
    private(set) var taxed: RunGermanVat.Reply?
    private(set) var held: RunPortfolio.Reply?
    private(set) var kept: RunShareLots.Reply?
    private(set) var averaged: RunAverageCost.Reply?
    private(set) var planned: RunBudget.Reply?
    private var turn = 0
    let tools: any ToolCaller
    private let clock: any Clock
    let when: WhenText

    public init(_ report: ReportName, of account: Guid? = nil, about party: Party? = nil, tools: any ToolCaller, clock: any Clock, when: WhenText) {
        (self.report, self.party) = (report, party)
        var ledger = LedgerChoices.usual(for: report)
        if let account { ledger.accounts = [account] }
        (self.ledger, start) = (ledger, ledger)
        chart = .usual(for: report)
        choices = .usual(for: report)
        budgeting = Self.usualBudgeting(for: report)
        self.tools = tools
        self.clock = clock
        self.when = when
        let today = when.dayOf(clock.now())
        // A sales tax is mostly paid for the quarter that is over, and a return is made in the first months of the next year.
        let isEarly = ["01", "02", "03", "04"].contains(today.rawValue.dropFirst(5).prefix(2))
        period = report == .taxStatement || report == .germanVat ? .lastQuarter : report.looksAhead ? .nextQuarter : report.isTaxReturn && isEarly ? .lastYear : .thisYear
        custom = StatementPeriod.thisYear.days(today: today) ?? (today, today)
    }

    /// GnuCash's chart adds up from the first period on.
    private static func usualBudgeting(for report: ReportName) -> BudgetChoices {
        var choices = BudgetChoices()
        choices.addsUp = report == .budgetChart
        return choices
    }

    // MARK: Names

    public static func title(of report: ReportName) -> String {
        switch report {
        case .balanceSheet: say("Balance sheet")
        case .accountSummary: say("Account summary")
        case .trialBalance: say("Trial balance")
        case .incomeStatement: say("Income statement")
        case .profitAndLoss: say("Profit and loss")
        case .equityStatement: say("Equity statement")
        case .cashFlow: say("Cash flow")
        case .transactionReport: say("Transaction report")
        case .transactionBreakdown: say("Transaction breakdown")
        case .generalLedger: say("General ledger")
        case .reconciliationReport: say("Reconciliation report")
        case .generalJournal: say("General journal")
        case .taxStatement: say("Sales tax statement")
        case .netWorth: say("Net worth")
        case .incomeAndExpenses: say("Income and expenses")
        case .cashFlowChart: say("Cash flow")
        case .averageBalance: say("Average balance")
        case .assetChart: say("Assets")
        case .liabilityChart: say("Liabilities")
        case .incomeChart: say("Income")
        case .expenseChart: say("Expenses")
        case .balanceForecast: say("Balance forecast")
        case .plannedSummary: say("Scheduled by account")
        case .budgetReport: say("Budget report")
        case .budgetIncome: say("Planned income statement")
        case .budgetBalance: say("Planned balance sheet")
        case .budgetFlow: say("Budget by account")
        case .budgetChart: say("Budget over time")
        case .customerSummary: say("Customer summary")
        case .receivableAging: say("Receivable aging")
        case .payableAging: say("Payable aging")
        case .investments: say("Investments")
        case .investmentGains: say("Investment gains")
        case .shareLots: say("Shares by lot")
        case .averageCost: say("Shares at average cost")
        case .securities: say("Currencies and shares")
        case .priceChart: say("Prices over time")
        case .taxReturn: say("US tax return")
        case .scheduleC: say("Schedule C (US)")
        case .scheduleE: say("Schedule E (US)")
        case .germanVat: say("German VAT return")
        case .register: say("Account report")
        case .party: say("Invoices and payments")
        case .several: say("Several reports")
        }
    }

    /// In GnuCash's groups.
    public static var groups: [(title: String, reports: [ReportName])] {
        [
            (say("Assets and liabilities"), [.balanceSheet, .accountSummary, .trialBalance, .equityStatement, .receivableAging, .payableAging]),
            (say("Income and expenses"), [.incomeStatement, .profitAndLoss, .cashFlow, .customerSummary]),
            (say("Shares and funds"), [.investments, .investmentGains, .shareLots, .averageCost, .securities, .priceChart]),
            (say("Transactions"), [.transactionReport, .transactionBreakdown, .generalLedger, .generalJournal, .reconciliationReport, .taxStatement, .taxReturn, .scheduleC, .scheduleE, .germanVat, .plannedSummary]),
            (say("Charts"), [.netWorth, .incomeAndExpenses, .cashFlowChart, .averageBalance, .balanceForecast, .assetChart, .liabilityChart, .incomeChart, .expenseChart]),
            (say("Budget"), [.budgetReport, .budgetIncome, .budgetBalance, .budgetFlow, .budgetChart]),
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

    public var title: String { party?.name ?? savedName ?? Self.title(of: report) }

    /// The one of the saved reports that this was opened from, or became.
    public private(set) var savedId: Guid?
    private var savedName: String?

    func savedAs(_ saved: SavedReport) { (savedId, savedName) = (saved.id, saved.name) }

    /// Empty for one that is only called what it is.
    var ownName: String { savedName ?? "" }

    /// On a page with others. It is not one of the saved reports itself.
    func called(_ name: String) { savedName = name.isEmpty ? nil : name }

    /// Everything that was chosen, to be kept under a name.
    public var settings: ReportSettings {
        get {
            var now = ReportSettings()
            (now.period, now.from, now.to) = (period.rawValue, period == .custom ? custom.from : nil, period == .custom ? custom.to : nil)
            (now.choices, now.ledger, now.chart, now.customers, now.tax, now.portfolio) = (choices, ledger, chart, customers, tax, portfolio)
            (now.lots, now.budgeting, now.capitalizes, now.feeWord) = (lots, budgeting, capitalizes, feeWord)
            now.aging = aging == AgingChoices() ? nil : aging
            return now
        }
        set {
            if let from = newValue.from, let to = newValue.to { custom = (min(from, to), max(from, to)) }
            if let known = StatementPeriod(rawValue: newValue.period), periods.contains(known) { period = known }
            // Twice, as the first time makes up for a change between one column and several.
            choices = newValue.choices
            choices = newValue.choices
            (ledger, chart, customers, tax, portfolio) = (newValue.ledger, newValue.chart, newValue.customers, newValue.tax, newValue.portfolio)
            aging = newValue.aging ?? AgingChoices()
            (lots, budgeting, capitalizes, feeWord) = (newValue.lots, newValue.budgeting, newValue.capitalizes, newValue.feeWord)
        }
    }

    // MARK: Days

    public var isOfOneDay: Bool {
        report == .balanceSheet && choices.step == nil || report == .accountSummary || report.isAging || report.isPortfolio || report == .securities || chart.view == .divided && (report == .assetChart || report == .liabilityChart)
    }

    public var periods: [StatementPeriod] { isOfOneDay ? [.thisYear, .lastMonth, .lastQuarter, .lastYear, .custom] : report.looksAhead ? StatementPeriod.future : report.isTaxReturn ? StatementPeriod.taxes : StatementPeriod.past }

    public func name(of period: StatementPeriod) -> String { StatementModel.name(of: period, isOfOneDay: isOfOneDay) }

    private var days: (from: Day, to: Day) {
        let days = period.days(today: when.dayOf(clock.now())) ?? custom
        // The return is about the whole year, also while it is not over.
        guard report.isTaxReturn, period == .thisYear, let end = Day(days.from.rawValue.prefix(4) + "-12-31") else { return days }
        return (days.from, end)
    }

    public var covers: String { report.isBudget ? budgetCovers : isOfOneDay ? when.fullDay(days.to) : say("\(when.fullDay(days.from)) to \(when.fullDay(days.to))") }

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
    public struct Question: Equatable {
        let report: RunReport
        let ledger: RunLedger?
        let chart: RunChart?
        let party: RunParty?
        let customers: RunCustomers?
        let aging: RunAging?
        let tax: RunTaxReturn?
        let vat: RunGermanVat?
        let portfolio: RunPortfolio?
        let lots: RunShareLots?
        let average: RunAverageCost?
        let budget: RunBudget?
    }

    public var question: Question {
        .init(
            report: RunReport(report, from: days.from, to: days.to, choices: choices),
            ledger: report.isLedger ? RunLedger(report, from: days.from, to: days.to, choices: ledger) : nil,
            chart: report.isChart ? RunChart(report, from: days.from, to: days.to, choices: chart) : nil,
            party: party.map { RunParty($0.id, isJob: $0.isJob, from: days.from, to: days.to, isAgedByPosting: isAgedByPosting) },
            customers: report == .customerSummary ? RunCustomers(from: days.from, to: days.to, choices: customers) : nil,
            aging: report.isAging ? RunAging(isReceivable: report == .receivableAging, day: days.to, choices: aging) : nil,
            tax: report.isTaxReturn ? RunTaxReturn(from: days.from, to: days.to, choices: tax) : nil,
            vat: report == .germanVat ? RunGermanVat(from: days.from, to: days.to, showsUnused: tax.showsUnused) : nil,
            portfolio: report.isPortfolio ? RunPortfolio(day: days.to, choices: portfolio) : nil,
            lots: report == .shareLots ? RunShareLots(from: days.from, to: days.to, choices: lots) : nil,
            average: report == .averageCost ? RunAverageCost(account: choices.accounts?.first, from: days.from, to: days.to, capitalizes: capitalizes, feeWord: feeWord) : nil,
            budget: report.isBudget ? RunBudget(report, choices: choices, budgeting: budgeting) : nil)
    }

    public func load() async {
        turn += 1
        let turn = turn
        do {
            let question = question
            if let ledger = question.ledger {
                let new = try await tools.call(ledger)
                guard turn == self.turn else { return }
                (listed, trouble) = (new, nil)
            } else if let chart = question.chart {
                let new = try await tools.call(chart)
                guard turn == self.turn else { return }
                (drawn, trouble) = (new, nil)
            } else if let budget = question.budget {
                let new = try await tools.call(budget)
                guard turn == self.turn else { return }
                (planned, trouble) = (new, nil)
            } else if let party = question.party {
                let new = try await tools.call(party)
                guard turn == self.turn else { return }
                (told, trouble) = (new, nil)
            } else if let customers = question.customers {
                let new = try await tools.call(customers)
                guard turn == self.turn else { return }
                (ranked, trouble) = (new, nil)
            } else if let aging = question.aging {
                let new = try await tools.call(aging)
                guard turn == self.turn else { return }
                (aged, trouble) = (new, nil)
            } else if let portfolio = question.portfolio {
                let new = try await tools.call(portfolio)
                guard turn == self.turn else { return }
                (held, trouble) = (new, nil)
            } else if let lots = question.lots {
                let new = try await tools.call(lots)
                guard turn == self.turn else { return }
                (kept, trouble) = (new, nil)
            } else if let average = question.average {
                let new = try await tools.call(average)
                guard turn == self.turn else { return }
                (averaged, trouble) = (new, nil)
            } else if let tax = question.tax {
                let new = try await tools.call(tax)
                guard turn == self.turn else { return }
                (filed, trouble) = (new, nil)
            } else if let vat = question.vat {
                let new = try await tools.call(vat)
                guard turn == self.turn else { return }
                (taxed, trouble) = (new, nil)
            } else {
                let new = try await tools.call(question.report)
                guard turn == self.turn else { return }
                (reply, trouble) = (new, nil)
            }
        } catch {
            if turn == self.turn, let found = LoadTrouble(error) {
                (aged, taxed) = (nil, nil)
                (reply, listed, drawn, told, ranked, filed, held, kept, averaged, planned, trouble) = (nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, found)
            }
        }
    }

    /// Its rows have details and more than one amount.
    public var hasDetails: Bool { report.isLedger || report.isChart || report == .party || report == .customerSummary || report == .taxReturn || [.budgetReport, .budgetFlow, .budgetChart].contains(report) }
    public var isKnown: Bool { taxed != nil || aged != nil || reply != nil || listed != nil || drawn != nil || told != nil || ranked != nil || filed != nil || held != nil || kept != nil || averaged != nil || planned != nil }
    public var isChanged: Bool {
        if report == .party { return isAgedByPosting || showsTax }
        if report.isAging { return aging != AgingChoices() }
        if report == .customerSummary { return customers != CustomerChoices() }
        if report.isTaxReturn || report == .germanVat { return tax != TaxChoices() }
        if report.isPortfolio { return portfolio != PortfolioChoices() }
        if report == .shareLots { return lots != LotChoices() }
        if report == .averageCost { return !capitalizes || feeWord != "Fee" }
        if report.isBudget {
            // Which budget and which periods is no option, but what the report is about.
            var usual = Self.usualBudgeting(for: report)
            (usual.budget, usual.first, usual.last) = (budgeting.budget, budgeting.first, budgeting.last)
            return choices != .usual(for: report) || budgeting != usual || chart.look != ChartChoices.usual(for: report).look
        }
        return report.isLedger ? ledger != start : report.isChart ? changes(chart) != .usual(for: report) : changes(choices) != .usual(for: report)
    }

    /// Nor is what a chart of prices is about.
    private func changes(_ chart: ChartChoices) -> ChartChoices {
        var chart = chart
        chart.unit = nil
        return chart
    }

    /// Which account a breakdown is about is no option.
    private func changes(_ choices: ReportChoices) -> ReportChoices {
        guard isOfOneAccount else { return choices }
        var choices = choices
        choices.accounts = nil
        return choices
    }

    public func resetOptions() {
        let accounts = isOfOneAccount ? choices.accounts : nil
        defer { if let accounts { choices.accounts = accounts } }
        let (budget, first, last) = (budgeting.budget, budgeting.first, budgeting.last)
        budgeting = Self.usualBudgeting(for: report)
        (budgeting.budget, budgeting.first, budgeting.last) = (budget, first, last)
        let unit = chart.unit
        (choices, ledger, chart, customers) = (.usual(for: report), start, .usual(for: report), CustomerChoices())
        chart.unit = unit
        aging = AgingChoices()
        (isAgedByPosting, showsTax, tax, portfolio, lots) = (false, false, TaxChoices(), PortfolioChoices(), LotChoices())
        (capitalizes, feeWord) = (true, "Fee")
    }

    public var caveat: String? {
        let isWhole: [Bool?] = [reply?.complete, averaged?.complete, listed?.complete, drawn?.complete, ranked?.complete, filed?.complete, taxed?.complete, planned?.complete]
        let isShort = isWhole.contains(false)
        let caveats = [chartCaveat, taxCaveat, vatCaveat, lotCaveat, isShort ? say("Some foreign balances have no exchange rate and are not counted.") : nil, aged.flatMap { $0.leftOut > 0 ? say("Left out because they are no longer active: \(count: $0.leftOut)") : nil }, held?.complete == false || kept?.complete == false ? say("Some shares have no price and are not counted.") : nil].compactMap(\.self)
        return caveats.isEmpty ? nil : caveats.joined(separator: " ")
    }

    /// Of the amounts, when there are more than one.
    public var columns: [String] {
        if let reply, !reply.accounts.isEmpty { return reply.accounts }
        if let reply, !reply.columns.isEmpty { return reply.columns.map { when.column($0.from, $0.to) } }
        if report == .scheduleC { return coupleColumns }
        if report.isAging { return Self.agingColumns }
        if report == .germanVat { return Self.vatColumns }
        if report == .scheduleE { return houseColumns }
        if report == .investmentGains { return Self.gainColumns(portfolio) }
        if report == .shareLots { return lotColumnNames }
        if report == .averageCost { return Self.averageColumns }
        guard report == .trialBalance else { return [] }
        guard choices.trial == .workSheet else { return [say("Debit"), say("Credit")] }
        return [
            say("Trial balance, debit"), say("Trial balance, credit"), say("Adjustments, debit"), say("Adjustments, credit"), say("Adjusted, debit"),
            say("Adjusted, credit"), say("Income statement, debit"), say("Income statement, credit"), say("Balance sheet, debit"),
            say("Balance sheet, credit"),
        ]
    }

    /// It can have a column for each month, quarter and so on.
    public var canBeSideBySide: Bool { [.balanceSheet, .incomeStatement, .profitAndLoss].contains(report) }
    /// It has them.
    public var isSideBySide: Bool { report == .scheduleC && !coupleColumns.isEmpty || !houseColumns.isEmpty || report.isAging || report == .germanVat || report == .investmentGains || report == .shareLots || report == .averageCost || reply.map { !$0.columns.isEmpty || !$0.accounts.isEmpty } ?? false }

    /// Something in it is not in the book's currency.
    public var hasOtherUnits: Bool { reply?.hasPrices == true && report != .cashFlow || listed?.hasPrices == true || drawn?.hasPrices == true || planned?.hasPrices == true }
    /// Where the worth of that comes from.
    public var prices: ReportChoices.Prices {
        get { drawn != nil ? chart.prices : listed == nil ? choices.prices : ledger.prices }
        set { (choices.prices, ledger.prices, chart.prices) = (newValue, newValue, newValue) }
    }

    public static func name(of prices: ReportChoices.Prices) -> String {
        switch prices {
        case .nearest: say("The price nearest to the day")
        case .before: say("The last price up to the day")
        case .latest: say("The latest price")
        case .averageCost: say("What they cost")
        case .weighted: say("The mean of all that was bought and sold")
        }
    }

    /// The one that a breakdown is about.
    public var account: Guid? {
        get { choices.accounts?.first ?? averaged?.account }
        set { choices.accounts = newValue.map { [$0] } }
    }

    /// The lines of a statement, real or planned.
    private var statement: (lines: [RunReport.Row], currency: String)? {
        reply.map { ($0.rows, $0.currency) } ?? planned.map { ($0.rows, $0.currency) }
    }

    public var rows: [Row] {
        if let planned, hasDetails { return budgetRows(planned) }
        if let filed { return report.isTaxForm ? businessRows(filed) : taxRows(filed) }
        if let aged { return agingRows(aged) }
        if let taxed { return vatRows(taxed) }
        guard let (lines, currency) = statement else { return listed.map(ledgerRows) ?? drawn.map(chartRows) ?? told.map(partyRows) ?? ranked.map(customerRows) ?? held.map(portfolioRows) ?? kept.map(lotRows) ?? averaged.map(averageRows) ?? [] }
        let units = reply?.units ?? []
        let rows = lines.enumerated().map { index, row in
            var account: Guid?, isHeading = false, isTotal = true, detail = "", transaction: TransactionHeader?
            switch row.kind {
            case .account(let id):
                (account, isTotal) = (id, false)
                detail = (row.details.map { $0.kind == .kind ? AccountFormModel.title(of: $0.text) : $0.text } + [row.own.map { AmountText.text($0.amount, currency: $0.unit) } ?? ""])
                    .filter { !$0.isEmpty }.joined(separator: " \u{B7} ")
            case .heading, .moneyIn, .moneyOut: (isHeading, isTotal) = (true, false)
            case .investments, .withdrawals: isTotal = false
            case .entry(let id, let day, let number):
                isTotal = false
                detail = [when.fullDay(day), number].filter { !$0.isEmpty }.joined(separator: " \u{B7} ")
                transaction = TransactionHeader(id: id, title: row.name, amount: "", date: day, currency: currency, isVoided: false, hasReceipt: false)
            default: isTotal = report != .equityStatement || row.kind != .net
            }
            return Row(
                id: index, title: title(of: row), depth: row.depth,
                amounts: row.each.map { $0.map { $0.map { AmountText.text($0.amount, currency: $0.unit) }.joined(separator: "\n") } } ?? row.amounts.enumerated().map { place, amount in
                    amount.map { AmountText.text($0, currency: units.indices.contains(place) ? units[place] : currency) } ?? ""
                }, account: account, isHeading: isHeading,
                isTotal: isTotal, detail: detail, transaction: transaction)
        }
        return rows + rateRows(from: rows.count)
    }

    /// Below a statement, what it counted with.
    private func rateRows(from start: Int) -> [Row] {
        let rates = reply?.rates ?? planned?.rates ?? [], currency = reply?.currency ?? planned?.currency ?? ""
        guard !rates.isEmpty else { return [] }
        func row(_ index: Int, _ title: String, _ amounts: [String], isHeading: Bool = false) -> Row {
            Row(id: start + index, title: title, depth: 0, amounts: amounts, account: nil, isHeading: isHeading, isTotal: false)
        }
        return [row(0, say("Exchange rates"), [], isHeading: true)] + rates.enumerated().map { index, rate in
            row(index + 1, "1 \(rate.unit)", rate.worth.map { $0.map { AmountText.typed($0) + " " + currency } ?? say("No price") })
        }
    }

    public static func name(of detail: ReportChoices.Detail) -> String {
        switch detail {
        case .code: say("Account code")
        case .kind: say("Kind")
        case .description: say("Description")
        case .notes: say("Notes")
        }
    }

    /// Whether it can tell what it counted with.
    public var hasRates: Bool { reply?.hasPrices == true || planned?.hasPrices == true && report != .budgetFlow }
    /// All of its accounts, or only some of them.
    public var canTakeSome: Bool { [.balanceSheet, .accountSummary, .incomeStatement, .profitAndLoss, .trialBalance, .plannedSummary, .equityStatement, .cashFlow].contains(report) }

    private func title(of row: RunReport.Row) -> String {
        switch row.kind {
        case .heading(let part): Self.title(of: part)
        case .account, .entry: row.name
        case .subtotal: say("Total \(row.name)")
        case .total(let part): Self.total(of: part)
        case .earnings: say("Retained earnings")
        case .gains: say("Unrealized gains")
        case .liabilitiesAndEquity: say("Liabilities and equity")
        case .net: say("Net profit")
        case .sums: say("Total")
        case .capitalBefore: say("Capital on \(when.fullDay(days.from))")
        case .capitalAfter: say("Capital on \(when.fullDay(days.to))")
        case .investments: say("Put in by the owners")
        case .withdrawals: say("Taken out by the owners")
        case .growth: say("Change in capital")
        case .moneyIn: say("Money in from")
        case .totalIn: say("Money in")
        case .moneyOut: say("Money out to")
        case .totalOut: say("Money out")
        case .difference: say("Difference")
        case .before(let part): say("\(Self.title(of: part)), before")
        case .planned(let part): say("\(Self.title(of: part)), planned")
        case .earningsBefore: say("Earnings, before")
        case .earningsPlanned: say("Earnings, planned")
        case .unplaced: say("Assets not placed yet")
        }
    }

    // MARK: To take away

    /// Numbers without a currency sign, so that any spreadsheet can count them.
    public var csv: String {
        if let listed { return ledgerCsv(listed) }
        if let drawn { return chartCsv(drawn) }
        if let told { return partyCsv(told) }
        if let ranked { return customerCsv(ranked) }
        if let aged { return agingCsv(aged) }
        if let taxed { return vatCsv(taxed) }
        if let filed { return report.isTaxForm ? businessCsv(filed) : taxCsv(filed) }
        if let held { return portfolioCsv(held) }
        if let kept { return lotCsv(kept) }
        if let averaged { return averageCsv(averaged) }
        if let planned, hasDetails { return budgetCsv(planned) }
        if report == .transactionBreakdown { return breakdownCsv }
        let head = ([say("Level"), say("Name")] + (columns.isEmpty ? [say("Amount")] : columns)).map(Self.field)
        let lines = (statement?.lines ?? []).map { row in
            // Several in a cell are "19305.90 USD; 2050.50 EUR".
            [String(row.depth), Self.field(title(of: row))]
                + (row.each.map { $0.map { Self.field($0.map { "\($0.amount.rawValue) \($0.unit)" }.joined(separator: "; ")) } } ?? row.amounts.map { $0?.rawValue ?? "" })
        }
        let rates = (reply?.rates ?? planned?.rates ?? []).map { ["", Self.field("1 \($0.unit)")] + $0.worth.map { $0 ?? "" } }
        return ([head] + lines + rates).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    private var breakdownCsv: String {
        let units = reply?.units ?? []
        let head = [say("Date"), say("Number"), say("Description")] + columns.enumerated().map { units.indices.contains($0) ? "\($1) (\(units[$0]))" : $1 }
        let lines = (reply?.rows ?? []).map { row in
            var start = ["", "", Self.field(title(of: row))]
            if case .entry(_, let day, let number) = row.kind { start = [day.rawValue, Self.field(number), start[2]] }
            return start + row.amounts.map { $0?.rawValue ?? "" }
        }
        return ([head.map(Self.field)] + lines).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    /// A name that starts like a formula would be worked out by a spreadsheet, so it gets an apostrophe.
    static func field(_ text: String) -> String {
        let isFormula = text.first.map { "=+-@\t\r".contains($0) } ?? false
        let safe = isFormula ? "'" + text : text
        guard isFormula || safe.contains(where: { ",\"\n\r".contains($0) }) else { return safe }
        return "\"" + safe.replacing("\"", with: "\"\"") + "\""
    }

    /// Pages of HTML that need nothing from anywhere else.
    public func html(isRightToLeft: Bool = false, paper: ReportPaper = .init()) -> String {
        let (html, size) = printed(isRightToLeft: isRightToLeft, heading: "h1")
        return paper.html(html, size: size, isRightToLeft: isRightToLeft)
    }

    /// Without the head of the page, and how large its letters are.
    func printed(isRightToLeft: Bool, heading: String) -> (html: String, size: Int) {
        let start = isRightToLeft ? "right" : "left"
        let head = columns.isEmpty ? "" : "<tr><th></th>" + columns.map { "<th class=\"n\">\(PrintedPage.safe($0))</th>" }.joined() + "</tr>"
        if let listed { return page(ledgerTables(listed, start: start), columns: 8, heading: heading) }
        if let told { return page(partyTables(told), columns: 8, heading: heading) }
        if let ranked { return page(customerTable(ranked), columns: 5, heading: heading) }
        if let planned, hasDetails { return page(budgetTable(planned), columns: 4, heading: heading) }
        if let drawn {
            let table = chartTable(drawn)
            return page(table.html, columns: table.columns, heading: heading)
        }
        let body = rows.map { row in
            let style = row.isHeading ? " class=\"h\"" : row.isTotal ? " class=\"t\"" : ""
            let amounts = row.amounts.map { "<td class=\"n\">\(PrintedPage.safe($0))</td>" }.joined()
            return "<tr\(style)><td style=\"padding-\(start): \(row.depth * 14)pt\">\(PrintedPage.safe(row.title))\(row.detail.isEmpty ? "" : "<br><small>" + PrintedPage.safe(row.detail) + "</small>")</td>\(amounts)</tr>"
        }.joined()
        return page("<table>\(head)\(body)</table>", columns: columns.count, heading: heading)
    }

    private func page(_ content: String, columns: Int, heading: String) -> (html: String, size: Int) {
        let note = caveat.map { "<p>\(PrintedPage.safe($0))</p>" } ?? ""
        return ("<\(heading)>\(PrintedPage.safe(title))</\(heading)><p>\(PrintedPage.safe(covers))</p>\(content)\n\(note)", columns > 8 ? 6 : columns > 2 ? 8 : 10)
    }
}
