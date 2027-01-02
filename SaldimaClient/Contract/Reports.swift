// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The reports that GnuCash has too, under its names.
public enum ReportName: String, Codable, CaseIterable, Identifiable, Sendable {
    case balanceSheet, accountSummary, trialBalance, equityStatement, incomeStatement, profitAndLoss, cashFlow
    /// One account's transactions, with a column for each account that they touch.
    case transactionBreakdown
    case transactionReport, generalLedger, generalJournal, reconciliationReport, taxStatement
    case netWorth, incomeAndExpenses, cashFlowChart, averageBalance, assetChart, liabilityChart, incomeChart, expenseChart
    /// What will be, with everything that is scheduled. The first is a chart.
    case balanceForecast, plannedSummary
    /// About a budget, asked for with `RunBudget`.
    case budgetReport, budgetIncome, budgetBalance, budgetFlow, budgetChart
    /// What each customer brought in, asked for with `RunCustomers`.
    case customerSummary
    /// Who owes, and whom is owed, by how late it is. Asked for with `RunAging`.
    case receivableAging, payableAging
    /// What shares are worth, and what they brought, asked for with `RunPortfolio`.
    case investments, investmentGains
    /// By when they were bought, asked for with `RunShareLots`.
    case shareLots
    /// All that happened to one kind of shares, asked for with `RunAverageCost`.
    case averageCost
    /// The assets by what they are kept in, and what one share or currency was worth from day to day. Both are drawn.
    case securities, priceChart
    /// What goes on the American tax return, asked for with `RunTaxReturn`.
    case taxReturn
    /// One form for each business of a person, with all its sums. It is asked for in the same way.
    case scheduleC
    /// The same for each house or apartment that is rented out.
    case scheduleE
    /// The German advance return for value added tax, asked for with `RunGermanVat`.
    case germanVat
    /// Of one account. It is opened from that account.
    case register
    /// About one customer, vendor, employee or job, asked for with `RunParty`. It is opened from there.
    case party
    /// Other reports on one page, which its settings hold.
    case several

    public var id: Self { self }
    /// It lists transactions, and is asked for with `RunLedger`.
    public var isLedger: Bool {
        switch self {
        case .transactionReport, .generalLedger, .generalJournal, .reconciliationReport, .taxStatement, .register: true
        default: false
        }
    }
    /// It is drawn, and is asked for with `RunChart`.
    public var isChart: Bool {
        switch self {
        case .netWorth, .incomeAndExpenses, .cashFlowChart, .averageBalance, .assetChart, .liabilityChart, .incomeChart, .expenseChart, .balanceForecast, .securities, .priceChart: true
        default: false
        }
    }
    public var isPortfolio: Bool { self == .investments || self == .investmentGains }
    public var isBudget: Bool {
        switch self {
        case .budgetReport, .budgetIncome, .budgetBalance, .budgetFlow, .budgetChart: true
        default: false
        }
    }
    /// About the American tax return.
    public var isTaxReturn: Bool { self == .taxReturn || isTaxForm }
    public var isAging: Bool { self == .receivableAging || self == .payableAging }
    /// It follows a form line by line.
    public var isTaxForm: Bool { self == .scheduleC || self == .scheduleE }
    /// Its days are still to come.
    public var looksAhead: Bool { self == .balanceForecast || self == .plannedSummary }
}

/// The parts of a statement.
public enum StatementPart: String, Codable, CaseIterable, Identifiable, Sendable {
    case assets, liabilities, equity, income, expenses

    public var id: Self { self }
}

/// Everything that can be chosen. Each report looks at what it knows, and starts as GnuCash starts.
public struct ReportChoices: Codable, Equatable, Sendable {
    public enum Parents: String, Codable, CaseIterable, Identifiable, Sendable {
        case own, total, hidden
        public var id: Self { self }
    }

    /// What an account summary says about each account.
    public enum Detail: String, Codable, CaseIterable, Identifiable, Sendable {
        case code, kind, description, notes
        public var id: Self { self }
    }

    public enum Trial: String, Codable, CaseIterable, Identifiable, Sendable {
        case current, beforeAdjusting, workSheet
        public var id: Self { self }
    }

    /// Where the worth of other currencies and of shares comes from.
    public enum Prices: String, Codable, CaseIterable, Identifiable, Sendable {
        case nearest, before, latest, averageCost, weighted
        public var id: Self { self }
    }

    /// Finds entries by their description.
    public struct Pattern: Codable, Equatable, Sendable {
        public var text: String
        public var isCaseSensitive = false
        public var isRegularExpression = false

        public init(_ text: String) { self.text = text }
    }

    /// Nil for all.
    public var levels: Int? = 3
    public var isFlat = false
    public var parents = Parents.own
    public var hasSubtotals = false
    public var showsUnused = true
    public var blanksZeros = false
    public var prices = Prices.nearest
    public var showsOwnUnits = true
    /// Below it all, what one of each other currency and share is worth.
    public var showsRates = false
    /// Side by side: nothing is turned into the currency of the book, and there is a sum for each.
    public var keepsUnits = false
    /// Of an account summary.
    public var details: Set<Detail> = []
    public var hasEquityLast = true
    /// Of a balance sheet: the income and the expenses that its retained earnings come from.
    public var showsEarnings = false
    public var hasIncomeFirst = true
    public var untitled: Set<StatementPart> = []
    public var untotalled: Set<StatementPart> = []
    public var trial = Trial.current
    public var closing = Pattern("Closing Entries")
    public var adjusting = Pattern("Adjusting Entries")
    /// On the work sheet: whose adjustments are not set off against each other, and what else belongs to the income statement.
    public var gross: Set<Guid>?
    public var incomeSummary: Set<Guid>?
    /// Nil for those that the report takes by itself.
    public var accounts: Set<Guid>?
    public var includesChildren = false
    /// They have to be in the description, just like that.
    public var words = ""
    public var mostColumns = 10
    /// A statement with a column for each time this long.
    public var step: ChartChoices.Step?
    public var isNewestFirst = true
    /// And one for all the days.
    public var hasWhole = false

    public init() {}

    /// As GnuCash starts this one.
    public static func usual(for report: ReportName) -> ReportChoices {
        var choices = ReportChoices()
        if report == .budgetReport { choices.levels = 2 }
        if report == .trialBalance { choices.prices = .averageCost }
        if report == .budgetFlow { choices.prices = .latest }
        return choices
    }
}

public struct RunReport: ToolCall, Equatable {
    public static let name = "run_report"

    public let report: ReportName
    /// One that is of a single day looks only at the last.
    public let from: Day
    public let to: Day
    public let choices: ReportChoices

    public init(_ report: ReportName, from: Day, to: Day, choices: ReportChoices = .init()) {
        self.report = report
        self.from = from
        self.to = to
        self.choices = choices
    }

    public struct Row: Codable, Equatable, Sendable {
        public enum Kind: Codable, Equatable, Sendable {
            case heading(StatementPart)
            case account(Guid)
            case subtotal(Guid)
            case total(StatementPart)
            case earnings, gains, liabilitiesAndEquity, net, sums
            case capitalBefore, capitalAfter, investments, withdrawals, growth
            case moneyIn, totalIn, moneyOut, totalOut, difference
            /// Of a budget: what there was before it, and what it adds.
            case before(StatementPart), planned(StatementPart)
            case earningsBefore, earningsPlanned, unplaced
            /// A transaction, named by its description.
            case entry(Guid, day: Day, number: String)
        }

        public let kind: Kind
        /// Of the account.
        public let name: String
        public let depth: Int
        /// Nil for a blank.
        public let amounts: [Amount?]
        /// What is in the account in its own unit, such as "20.50" of "EUR". Nil in the book's currency.
        public var own: Own?
        /// When each currency stays by itself: for each column all that there is, and `amounts` is empty then.
        public var each: [[Own]]?
        /// The details of the account that were asked for, in their order. A kind is "BANK".
        public var details: [Detail] = []

        public struct Detail: Codable, Equatable, Sendable {
            public let kind: ReportChoices.Detail
            public let text: String

            public init(kind: ReportChoices.Detail, text: String) { (self.kind, self.text) = (kind, text) }
        }

        public struct Own: Codable, Equatable, Sendable {
            public let amount: Amount
            public let unit: String

            public init(amount: Amount, unit: String) { (self.amount, self.unit) = (amount, unit) }
        }

        public init(kind: Kind, name: String, depth: Int, amounts: [Amount?], own: Own? = nil) {
            self.own = own
            self.kind = kind
            self.name = name
            self.depth = depth
            self.amounts = amounts
        }
    }

    public struct Column: Codable, Equatable, Sendable {
        /// A balance is of one day, and both are the same.
        public let from: Day
        public let to: Day

        public init(from: Day, to: Day) { (self.from, self.to) = (from, to) }
    }

    /// What one of another currency or share is worth.
    public struct Rate: Codable, Equatable, Sendable {
        public let unit: String
        /// "1.1825", one for each column. Nil when nothing says it.
        public let worth: [String?]

        public init(unit: String, worth: [String?]) { (self.unit, self.worth) = (unit, worth) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let rows: [Row]
        /// Empty when nobody asks for them.
        public let rates: [Rate]
        /// False when something in another currency could not be counted.
        public let complete: Bool
        /// Of a statement with several, one for each amount.
        public let columns: [Column]
        /// Or the name of an account above each.
        public let accounts: [String]
        /// What the amounts of each are in. Empty when all are in the currency of the report.
        public let units: [String]
        /// The book has accounts in other currencies or shares, and the prices of these matter here.
        public let hasPrices: Bool

        public init(currency: String, rows: [Row], complete: Bool, columns: [Column] = [], accounts: [String] = [], units: [String] = [], hasPrices: Bool = false, rates: [Rate] = []) {
            self.rates = rates
            self.units = units
            self.hasPrices = hasPrices
            self.currency = currency
            self.rows = rows
            self.complete = complete
            self.columns = columns
            self.accounts = accounts
        }
    }
}
