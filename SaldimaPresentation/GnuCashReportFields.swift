// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Which option of GnuCash is which choice here. Each line says it in both directions.
extension GnuCashReports {
    struct Field {
        /// "Display/Omit zero balance figures", the page and the name.
        let key: String
        /// Nil when there is nothing to say.
        let read: (ReportSettings) -> SchemeValue?
        /// False for a value that does not exist here.
        let write: (SchemeValue, inout ReportSettings) -> Bool
    }

    private typealias Path<Value> = WritableKeyPath<ReportSettings, Value>

    static func guids(_ value: SchemeValue?) -> Set<Guid> {
        switch value {
        case .text(let guid): Set([Guid(guid)].compactMap(\.self))
        case .list(let parts): Set(parts.compactMap { if case .text(let guid) = $0 { Guid(guid) } else { nil } })
        default: []
        }
    }

    static func list(_ accounts: Set<Guid>) -> SchemeValue { .list(accounts.map(\.rawValue).sorted().map(SchemeValue.text)) }

    private static func flag(_ key: String, _ path: Path<Bool>, _ isOn: Bool = true) -> Field {
        .init(key: key, read: { .bool($0[keyPath: path] == isOn) }, write: { value, settings in
            // "Parent account subtotals" has words for it.
            guard let is_ = [SchemeValue.bool(true): true, .bool(false): false, .symbol("t"): true, .symbol("f"): false][value] else { return false }
            settings[keyPath: path] = is_ == isOn
            return true
        })
    }

    /// It is there, but no number depends on it.
    private static func still(_ key: String) -> Field { .init(key: key, read: { _ in nil }, write: { _, _ in true }) }

    private static func choice<Value: Equatable>(_ key: String, _ path: Path<Value>, _ values: [(String, Value)]) -> Field {
        .init(key: key, read: { settings in values.first { $0.1 == settings[keyPath: path] }.map { .symbol($0.0) } }, write: { value, settings in
            guard case .symbol(let name) = value, let found = values.first(where: { $0.0 == name }) else { return false }
            settings[keyPath: path] = found.1
            return true
        })
    }

    private static func number(_ value: SchemeValue) -> Int? { if case .number(let digits) = value { Double(digits).flatMap { Int(exactly: $0.rounded()) } } else { nil } }

    private static func levels(_ path: Path<Int?>, _ key: String = "Accounts/Levels of Subaccounts") -> Field {
        .init(key: key, read: { $0[keyPath: path].map { .number("\($0)") } ?? .symbol("all") }, write: { value, settings in
            guard value == .symbol("all") || number(value) != nil else { return false }
            settings[keyPath: path] = number(value)
            return true
        })
    }

    private static func count(_ key: String, _ path: Path<Int?>) -> Field {
        .init(key: key, read: { $0[keyPath: path].map { .number("\($0)") } }, write: { value, settings in
            guard let number = number(value) else { return false }
            settings[keyPath: path] = min(max(number, 2), 24)
            return true
        })
    }

    private static func amount(_ key: String, _ path: Path<Amount?>) -> Field {
        .init(key: key, read: { $0[keyPath: path].map { .number($0.rawValue) } }, write: { value, settings in
            guard case .number(let digits) = value, let money = try? Money.parseHalfUp(digits, fraction: 100), let text = try? money.formatted(fraction: 100) else { return false }
            settings[keyPath: path] = Amount(text)
            return true
        })
    }

    private static func text(_ key: String, _ path: Path<String>) -> Field {
        .init(key: key, read: { .text($0[keyPath: path]) }, write: { value, settings in
            guard case .text(let words) = value else { return false }
            settings[keyPath: path] = words
            return true
        })
    }

    private static func accounts(_ path: Path<Set<Guid>?>, _ key: String = "Accounts/Accounts") -> Field {
        .init(key: key, read: { $0[keyPath: path].map(list) }, write: { value, settings in
            let chosen = guids(value)
            settings[keyPath: path] = chosen.isEmpty ? nil : chosen
            return true
        })
    }

    private static func member<Value: Hashable>(_ key: String, _ path: Path<Set<Value>>, _ one: Value, _ isIn: Bool = true) -> Field {
        .init(key: key, read: { .bool($0[keyPath: path].contains(one) == isIn) }, write: { value, settings in
            guard case .bool(let is_) = value else { return false }
            if is_ == isIn { settings[keyPath: path].insert(one) } else { settings[keyPath: path].remove(one) }
            return true
        })
    }

    private static let prices: [(String, ReportChoices.Prices)] = [
        ("pricedb-nearest", .nearest), ("pricedb-before", .before), ("pricedb-latest", .latest), ("average-cost", .averageCost), ("weighted-average", .weighted),
    ]
    private static let steps: [(String, ChartChoices.Step)] = [
        ("DayDelta", .day), ("WeekDelta", .week), ("TwoWeekDelta", .twoWeeks), ("MonthDelta", .month), ("QuarterDelta", .quarter), ("HalfYearDelta", .halfYear), ("YearDelta", .year),
    ]
    private static var stepsOrNone: [(String, ChartChoices.Step?)] { steps.map { ($0.0, $0.1) } }

    private static func pattern(_ word: String, _ path: Path<ReportChoices.Pattern>) -> [Field] {
        [
            text("Entries/\(word) Entries pattern", path.appending(path: \.text)), flag("Entries/\(word) Entries pattern is case-sensitive", path.appending(path: \.isCaseSensitive)),
            flag("Entries/\(word) Entries Pattern is regular expression", path.appending(path: \.isRegularExpression)),
        ]
    }

    private static func section(_ word: String, _ part: StatementPart) -> [Field] {
        [member("Display/Label the \(word) section", \.choices.untitled, part, false), member("Display/Include \(word) total", \.choices.untotalled, part, false)]
    }

    private static var some: [Field] { [accounts(\.choices.accounts), flag("Commodities/Show Exchange Rates", \.choices.showsRates)] }
    private static var source: Field { choice("General/Price Source", \.chart.prices, prices) }

    private static var table: [Field] {
        some + [
            levels(\.choices.levels), flag("Accounts/Flatten list to depth limit", \.choices.isFlat), choice("Commodities/Price Source", \.choices.prices, prices),
            flag("Commodities/Show Foreign Currencies", \.choices.showsOwnUnits), flag("Display/Include accounts with zero total balances", \.choices.showsUnused),
            flag("Display/Omit zero balance figures", \.choices.blanksZeros),
            choice("Display/Parent account balances", \.choices.parents, [("immediate-bal", .own), ("recursive-bal", .total), ("omit-bal", .hidden)]),
            .init(key: "Display/Parent account subtotals", read: { .symbol($0.choices.hasSubtotals ? "t" : "f") }, write: flag("", \.choices.hasSubtotals).write),
        ]
    }

    private static func columns(_ parts: [StatementPart]) -> [Field] {
        func all(_ key: String, _ path: Path<Set<StatementPart>>) -> Field {
            .init(key: key, read: { .bool(!parts.allSatisfy($0[keyPath: path].contains)) }, write: { value, settings in
                guard case .bool(let isOn) = value else { return false }
                settings[keyPath: path] = isOn ? [] : Set(parts)
                return true
            })
        }
        return some + [
            levels(\.choices.levels), choice("Commodities/Price Source", \.choices.prices, prices), flag("Commodities/Show original currency amount", \.choices.showsOwnUnits),
            flag("Display/Include accounts with zero total balances", \.choices.showsUnused), flag("Display/Omit zero balance figures", \.choices.blanksZeros),
            .init(key: "Display/Parent account amounts include children", read: { .bool($0.choices.parents == .total) }, write: { value, settings in
                guard case .bool(let isOn) = value else { return false }
                settings.choices.parents = isOn ? .total : .own
                return true
            }),
            flag("Commodities/Common Currency", \.choices.keepsUnits, false), all("Display/Label sections", \.choices.untitled), all("Display/Include totals", \.choices.untotalled),
            choice("General/Period duration", \.choices.step, [("disabled", nil)] + stepsOrNone), flag("General/Period order is most recent first", \.choices.isNewestFirst),
            flag("General/If more than 1 period column, include overall period?", \.choices.hasWhole),
        ]
    }

    private static func sort(_ word: String, _ path: Path<LedgerChoices.Sort>) -> [Field] {
        [
            choice("Sorting/\(word) Key", path.appending(path: \.key), [
                ("account-name", .account), ("account-code", .accountCode), ("date", .date), ("reconciled-date", .reconciledDay), ("reconciled-status", .state), ("register-order", .register),
                ("corresponding-acc-name", .otherAccount), ("corresponding-acc-code", .otherAccountCode), ("amount", .amount), ("description", .description), ("number", .number),
                ("t-number", .number), ("memo", .memo), ("notes", .notes), ("none", .none),
            ]),
            choice("Sorting/\(word) Sort Order", path.appending(path: \.isDescending), [("ascend", false), ("descend", true)]),
            choice("Sorting/\(word) Subtotal for Date Key", path.appending(path: \.period), [
                ("none", .none), ("daily", .day), ("weekly", .week), ("monthly", .month), ("quarterly", .quarter), ("yearly", .year),
            ]),
            flag("Sorting/\(word) Subtotal", path.appending(path: \.hasSubtotals)),
        ]
    }

    private static var ledger: [Field] {
        let columns: [(String, LedgerChoices.Column)] = [
            ("Date", .day), ("Reconciled Date", .reconciled), ("Date Entered", .entered), ("Num", .number), ("Description", .description), ("Memo", .memo), ("Notes", .notes),
            ("Account Name", .account), ("Other Account Name", .otherAccount), ("Account Balance", .balance), ("Account Code", .accountCode), ("Other Account Code", .otherAccountCode),
            ("Shares", .shares), ("Price", .price), ("Invoice", .invoice),
        ]
        let running = Field(key: "Display/Running Totals", read: { .symbol($0.ledger.columns.contains(.running) ? "all" : "none") }, write: { value, settings in
            if value == .symbol("none") { settings.ledger.columns.remove(.running) } else { settings.ledger.columns.insert(.running) }
            return true
        })
        return columns.map { member("Display/\($0.0)", \.ledger.columns, $0.1) } + [running] + sort("Primary", \.ledger.first) + sort("Secondary", \.ledger.second) + [
            choice("General/Date Filter", \.ledger.day, [("posted", .posted), ("reconciled", .reconciled), ("entered", .entered)]),
            choice("Display/Sign Reverses", \.ledger.signs, [("credit-accounts", .creditAccounts), ("global", .creditAccounts), ("income-expense", .incomeAndExpenses), ("none", .asInTheBook)]),
            choice("Display/Detail Level", \.ledger.hasOtherSides, [("single", false), ("multi-line", true)]), choice("Display/Amount", \.ledger.hasDebitAndCredit, [("double", true), ("single", false)]),
            flag("Display/Grand Total", \.ledger.hasGrandTotal), flag("Display/Subtotal Table", \.ledger.hasSummary),
            flag("Sorting/Show subtotals only (hide transactional data)", \.ledger.hasOnlyTotals), flag("Sorting/Show Full Account Name", \.ledger.hasFullNames),
            flag("Sorting/Show Account Code", \.ledger.hasCodes), text("Filter/Account Name Filter", \.ledger.accountSearch.text),
            flag("Filter/Use regular expressions for account name filter", \.ledger.accountSearch.isRegularExpression),
            flag("Filter/Account Name Filter excludes matched strings", \.ledger.accountSearch.excludes), text("Filter/Transaction Filter", \.ledger.search.text),
            flag("Filter/Use regular expressions for transaction filter", \.ledger.search.isRegularExpression),
            flag("Filter/Transaction Filter excludes matched strings", \.ledger.search.excludes), flag("Filter/Transaction Filter is case insensitive", \.ledger.search.ignoresCase),
            choice("Filter/Reconciled Status", \.ledger.state, [("all", nil), ("unreconciled", .open), ("cleared", .cleared), ("reconciled", .reconciled)]),
            choice("Filter/Void Transactions", \.ledger.voids, [("non-void-only", .without), ("void-only", .only), ("both", .with)]),
            choice("Filter/Closing transactions", \.ledger.closing, [("exclude-closing", .without), ("closing-only", .only), ("include-both", .with)]),
            choice("Currency/Price Source", \.ledger.prices, prices), flag("Currency/Common Currency", \.ledger.keepsUnits, false), flag("Sorting/Show Account Description", \.ledger.hasDescriptions),
        ]
    }

    private static var divided: [Field] {
        [
            accounts(\.chart.accounts), source, levels(\.chart.levels), choice("Display/Sort Method", \.chart.order, [("amount", .amount), ("acct-code", .code), ("alphabetical", .name)]),
            flag("Display/Show long names", \.chart.hasLongNames), count("Display/Maximum Slices", \.chart.maximum), choice("General/Show Average", \.chart.average, [("None", nil)] + stepsOrNone),
        ]
    }

    static func fields(_ template: Template) -> [Field] {
        let step = choice("General/Step Size", \.chart.step, steps)
        switch template.report {
        case .balanceSheet where template.hasColumns: return columns([.assets, .liabilities, .equity])
        case .incomeStatement where template.hasColumns: return columns([.income, .expenses])
        case .balanceSheet where template.usual.choices.showsEarnings:
            return [
                levels(\.choices.levels), flag("Accounts/Flatten list to depth limit", \.choices.isFlat), choice("Commodities/Price Source", \.choices.prices, prices),
                flag("Commodities/Show Foreign Currencies", \.choices.showsOwnUnits), flag("Accounts/Exclude accounts with zero total balances", \.choices.showsUnused, false),
            ]
        case .balanceSheet: return table + section("assets", .assets) + section("liabilities", .liabilities) + section("equity", .equity) + [flag("General/Use standard US layout", \.choices.hasEquityLast)]
        case .incomeStatement, .profitAndLoss:
            return table + section("revenue", .income) + section("expense", .expenses) + pattern("Closing", \.choices.closing)
                + [flag("Display/Display in standard, income first, order", \.choices.hasIncomeFirst)]
        case .accountSummary, .plannedSummary:
            return table + [
                member("Display/Account Code", \.choices.details, .code), member("Display/Account Type", \.choices.details, .kind),
                member("Display/Account Description", \.choices.details, .description), member("Display/Account Notes", \.choices.details, .notes),
            ]
        case .trialBalance:
            return pattern("Closing", \.choices.closing) + pattern("Adjusting", \.choices.adjusting) + some + [
                still("Accounts/Levels of Subaccounts"), choice("Commodities/Price Source", \.choices.prices, prices),
                accounts(\.choices.gross, "Merchandising/Gross adjustment accounts."), accounts(\.choices.incomeSummary, "Merchandising/Income summary accounts"),
                choice("General/Report variation", \.choices.trial, [("current", .current), ("pre-adj", .beforeAdjusting), ("work-sheet", .workSheet)]),
            ]
        case .equityStatement: return some + [choice("Commodities/Price Source", \.choices.prices, prices)] + pattern("Closing", \.choices.closing)
        case .cashFlow:
            return [
                accounts(\.choices.accounts, "Accounts/Account"), flag("Accounts/Always show sub-accounts", \.choices.includesChildren), still("Accounts/Account Display Depth"),
                choice("General/Price Source", \.choices.prices, prices), flag("General/Show Exchange Rates", \.choices.showsRates),
            ]
        case .transactionReport, .generalLedger, .reconciliationReport: return [accounts(\.ledger.accounts)] + ledger
        case .taxStatement:
            return ledger + [
                accounts(\.ledger.sales, "Accounts/Sales"), accounts(\.ledger.purchases, "Accounts/Purchases"), accounts(\.ledger.taxes, "Accounts/Tax Accounts"),
                choice("Format/Report Format", \.ledger.taxForm, [("default", .plain), ("au-bas", .australia), ("uk-vat", .unitedKingdom)]),
                member("Format/Individual sales columns", \.ledger.taxDetails, .eachSale), member("Format/Individual purchases columns", \.ledger.taxDetails, .eachPurchase),
                member("Format/Individual tax columns", \.ledger.taxDetails, .eachTax), member("Format/Gross Balance", \.ledger.taxDetails, .grossBalance),
                member("Format/Net Balance", \.ledger.taxDetails, .netBalance), member("Format/Tax payable", \.ledger.taxDetails, .payable),
            ]
        case .transactionBreakdown: return [accounts(\.choices.accounts, "General/Account"), text("General/Description Filter", \.choices.words), .init(
            key: "General/Limit for number of columns", read: { .number("\($0.choices.mostColumns)") }, write: { value, settings in
                guard let number = number(value) else { return false }
                settings.choices.mostColumns = min(max(number, 2), 50)
                return true
            })]
        // GnuCash has no such report.
        case .scheduleC, .scheduleE, .germanVat: return []
        case .taxReturn:
            return [
                accounts(\.tax.accounts, "Accounts/Select Accounts (none = all)"), flag("Display/Do not print transaction detail", \.tax.showsTransactions, false),
                flag("Display/Do not use special date processing", \.tax.movesEstimates, false),
                choice("Display/Currency conversion date", \.tax.countsAtEnd, [("conv-to-tran-date", false), ("conv-to-report-date", true)]),
            ]
        case .receivableAging, .payableAging:
            return [
                choice("General/Sort By", \.agingOrUsual.order, [("name", .name), ("total", .total), ("oldest-bracket", .oldest)]),
                choice("General/Sort Order", \.agingOrUsual.isDescending, [("increasing", false), ("decreasing", true)]), flag("General/Show zero balance items", \.agingOrUsual.showsSettled),
                choice("General/Due or Post Date", \.agingOrUsual.isAgedByPosting, [("duedate", false), ("postdate", true)]), flag("Display/Address 1", \.agingOrUsual.showsAddress),
                .init(key: "General/Show all owners including inactive", read: { .bool($0.agingOrUsual.hidesInactive != true) }, write: { value, settings in
                    guard case .bool(let shows) = value else { return false }
                    settings.agingOrUsual.hidesInactive = shows ? nil : true
                    return true
                }),
            ]
        case .customerSummary:
            return [
                choice("Display/Sort Column", \.customers.order, [("customername", .name), ("profit", .profit), ("markup", .markup), ("sales", .sales), ("expense", .costs)]),
                choice("Display/Sort Order", \.customers.isDescending, [("ascend", false), ("descend", true)]), flag("Display/Show Lines with All Zeros", \.customers.showsUnused),
                accounts(\.customers.incomes, "Income Accounts/Income Accounts"), accounts(\.customers.expenses, "Expense Accounts/Expense Accounts"),
                flag("Display/Show Inactive Customers", \.customers.showsInactive), flag("Display/Show Expense Column", \.customers.showsCosts),
            ]
        case .netWorth: return [accounts(\.chart.accounts), source, step, flag("Display/Show Asset & Liability", \.chart.hasBoth), flag("Display/Show Net Worth", \.chart.hasNet)]
        case .incomeAndExpenses: return [accounts(\.chart.accounts), source, step, flag("Display/Show Income/Expense", \.chart.hasBoth), flag("Display/Show Net Profit", \.chart.hasNet)]
        case .cashFlowChart: return [accounts(\.chart.accounts), source, step, flag("Display/Show Money In", \.chart.hasBoth), flag("Display/Show Net Flow", \.chart.hasNet)]
        case .averageBalance:
            return [
                accounts(\.chart.accounts), source, step, flag("Accounts/Include Sub-Accounts", \.chart.includesChildren),
                flag("Accounts/Exclude transactions between selected accounts", \.chart.leavesOutInner),
            ]
        case .balanceForecast:
            return [
                accounts(\.chart.accounts), source, choice("General/Interval", \.chart.step, steps), flag("Display/Show future minimum", \.chart.hasLowest),
                amount("Display/Reserve amount", \.chart.reserve), amount("Display/Target amount above reserve", \.chart.goal),
            ]
        case .assetChart, .liabilityChart, .incomeChart, .expenseChart:
            switch template.usual.chart.view {
            case .divided: return divided
            case .weekdays: return [accounts(\.chart.accounts), source, flag("Accounts/Include Sub-Accounts", \.chart.includesChildren)]
            case .overTime:
                return [
                    accounts(\.chart.accounts), source, levels(\.chart.levels), step, flag("Display/Show long account names", \.chart.hasLongNames), flag("Display/Use Stacked Charts", \.chart.isStacked),
                    count("Display/Maximum Bars", \.chart.maximum), flag("Display/Percentage chart", \.chart.hasShares),
                    choice("Display/Sort Method", \.chart.order, [("amount", .amount), ("acct-code", .code), ("alphabetical", .name)]),
                    choice("General/Show Average", \.chart.average, [("None", nil)] + stepsOrNone),
                ]
            }
        case .investments, .investmentGains:
            let gains = [
                choice("General/Basis calculation method", \.portfolio.basis, [("average-basis", .average), ("fifo-basis", .firstIn), ("filo-basis", .lastIn)]),
                choice("General/How to report brokerage fees", \.portfolio.fees, [("include-in-basis", .inBasis), ("include-in-gain", .inGain), ("ignore-brokerage", .leftOut)]),
                flag("General/Set preference for price list data", \.portfolio.prefersList),
            ]
            return [
                accounts(\.portfolio.accounts), flag("Accounts/Include accounts with no shares", \.portfolio.showsEmpty), choice("General/Price Source", \.portfolio.prices, prices),
            ] + (template.report == .investmentGains ? gains : [])
        case .shareLots:
            return [
                accounts(\.lots.accounts), choice("General/Price source", \.lots.prices, prices), flag("Display/Include closed lots", \.lots.showsClosed),
                flag("Accounts/Include accounts with no lots", \.lots.showsUnsorted), flag("Accounts/Include accounts with no shares", \.lots.showsEmpty),
                choice("Columns/Group gains by age (short term and long term)", \.lots.ages, [("no", .none), ("gains-only", .gains), ("gains-and-sales", .sales)]),
                .init(key: "Columns/Long term gains age (years)", read: { .number("\($0.lots.years)") }, write: { value, settings in
                    guard case .number(let digits) = value, let years = Double(digits) else { return false }
                    settings.lots.years = min(max(years, 0), 50)
                    return true
                }),
                flag("Columns/Show ROI columns", \.lots.hasReturns), flag("Display/Show lot split rows", \.lots.showsEntries),
                flag("Validation/Include only accounts with warnings", \.lots.showsOnlyDoubtful), member("Validation/Warn if a lot has a blank title", \.lots.warnings, .untitled),
                member("Validation/Warn if a lot has more than one bought split", \.lots.warnings, .mixed),
                member("Validation/Warn if a lot's balance drops below zero", \.lots.warnings, .belowZero),
                member("Validation/Warn if the 'Realized Gain/Loss' split(s) sum does not match the computed gains", \.lots.warnings, .gains),
                member("Validation/Warn if the account balance does not match the computed lots' end balance", \.lots.warnings, .balance),
                .init(key: "Validation/Warn if a split is not assigned to a lot", read: {
                    .symbol($0.lots.listsUnsorted ? "list" : $0.lots.warnings.contains(.unsorted) ? "count" : "no")
                }, write: { value, settings in
                    guard [.symbol("list"), .symbol("count"), .symbol("no")].contains(value) else { return false }
                    settings.lots.listsUnsorted = value == .symbol("list")
                    if value == .symbol("no") { settings.lots.warnings.remove(.unsorted) } else { settings.lots.warnings.insert(.unsorted) }
                    return true
                }),
            ]
        case .averageCost: return [accounts(\.choices.accounts, "General/Stock Account"), flag("General/Capitalise purchase commissions", \.capitalizes), text("General/Action field filter for fees", \.feeWord)]
        case .securities: return divided.filter { !["Accounts/Levels of Subaccounts", "General/Show Average"].contains($0.key) }
        case .priceChart:
            func unit(_ key: String, _ path: Path<UnitCard?>) -> Field {
                .init(key: key, read: { settings in
                    settings[keyPath: path].map { $0.isCurrency ? .text($0.code) : .list([.symbol("commodity-scm"), .text($0.space), .text($0.code)]) }
                }, write: { value, settings in
                    if case .text(let code) = value {
                        settings[keyPath: path] = UnitCard(space: "CURRENCY", code: code)
                        return true
                    }
                    guard case .list(let parts) = value, parts.count == 3, case .text(let space) = parts[1], case .text(let code) = parts[2] else { return false }
                    settings[keyPath: path] = UnitCard(space: space, code: code)
                    return true
                })
            }
            return [
                unit("Price/Price of Commodity", \.chart.unit), unit("General/Report's currency", \.chart.currency),
                choice("Price/Price Source", \.chart.quotes, [("actual-transactions", .paid), ("weighted-average", .mean), ("pricedb", .list)]), flag("Price/Invert prices", \.chart.isTurned),
            ]
        case .budgetReport, .budgetIncome, .budgetBalance, .budgetFlow, .budgetChart:
            let budget = Field(key: "General/Budget", read: { $0.budgeting.budget.map { .text($0.rawValue) } }, write: { value, settings in
                switch value {
                case .text(let guid), .symbol(let guid): settings.budgeting.budget = Guid(guid)
                default: return false
                }
                return settings.budgeting.budget != nil
            })
            switch template.report {
            case .budgetReport:
                return [
                    budget, accounts(\.choices.accounts, "Accounts/Account"), flag("Accounts/Always show sub-accounts", \.choices.includesChildren), levels(\.choices.levels, "Accounts/Account Display Depth"), flag("Accounts/Flatten list to depth limit", \.choices.isFlat),
                    flag("General/Include collapsed periods before selected.", \.budgeting.hasBefore), flag("General/Include collapsed periods after selected.", \.budgeting.hasAfter),
                    flag("Display/Show Budget Notes", \.budgeting.showsNotes), flag("General/Use accumulated amounts", \.budgeting.addsUp), flag("Display/Include accounts with zero total balances and budget values", \.choices.showsUnused),
                ]
            case .budgetIncome:
                return [budget] + table + section("revenue", .income) + section("expense", .expenses) + [flag("Display/Display in standard, income first, order", \.choices.hasIncomeFirst)]
            case .budgetBalance:
                return [budget, flag("Display/Include new/existing totals", \.budgeting.tellsNew)] + table + section("assets", .assets) + section("liabilities", .liabilities) + section("equity", .equity)
            case .budgetFlow:
                return [budget, accounts(\.choices.accounts, "Accounts/Account"), choice("General/Price Source", \.choices.prices, prices), .init(key: "General/Period", read: { $0.budgeting.first.map { .number("\($0 + 1)") } }, write: { value, settings in
                    guard let period = number(value) else { return false }
                    (settings.budgeting.first, settings.budgeting.last) = (max(0, period - 1), max(0, period - 1))
                    return true
                })]
            default:
                return [budget, still("Accounts/Levels of Subaccounts"), flag("Display/Running Sum", \.budgeting.addsUp), .init(key: "Accounts/Accounts", read: { $0.budgeting.account.map { list([$0]) } }, write: { value, settings in
                    // It draws a chart for each. Here it is one at a time.
                    settings.budgeting.account = guids(value).min { $0.rawValue < $1.rawValue }
                    return guids(value).count == 1
                })]
            }
        case .generalJournal, .register, .party, .several: return []
        }
    }
}

extension ReportSettings {
    /// Settings that were kept before there were any of these have none.
    var agingOrUsual: AgingChoices {
        get { aging ?? AgingChoices() }
        set { aging = newValue == AgingChoices() ? nil : newValue }
    }
}
