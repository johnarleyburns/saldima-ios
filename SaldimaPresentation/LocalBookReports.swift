// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The reports that GnuCash has too.
extension LocalBook {
    func report(_ call: RunReport) async throws -> RunReport.Reply {
        let store = try opened().store
        var book = try await store.reportBook()
        let currency = try await currency(of: store)
        let (from, to, choices) = (call.from.rawValue, call.to.rawValue, call.choices)
        if [.balanceSheet, .accountSummary, .incomeStatement, .profitAndLoss, .trialBalance, .plannedSummary].contains(call.report) { book = book.only(choices.accounts) }
        let titled = Self.parts(without: choices.untitled), totalled = Self.parts(without: choices.untotalled)
        let lines: [ReportLine]
        var planned: [Guid: Money] = [:]
        do {
            if choices.step != nil || choices.keepsUnits && book.hasOtherUnits, [.balanceSheet, .incomeStatement, .profitAndLoss].contains(call.report) {
                return try columns(call, every: choices.step.map(Self.step), of: book, currency: currency)
            }
            switch call.report {
            case .balanceSheet:
                var options = BalanceSheetOptions()
                (options.table, options.hasEquityLast, options.headings, options.totals) = (Self.table(choices), choices.hasEquityLast, titled, totalled)
                options.showsEarnings = choices.showsEarnings
                lines = try book.balanceSheet(on: to, options)
            case .transactionBreakdown: return try await breakdown(call, of: book, in: store, currency: currency)
            case .plannedSummary:
                planned = try await store.plannedChanges(from: from, to: to, hasDecimalComma: Self.hasDecimalComma)
                lines = try book.plannedSummary(planned, on: to, Self.table(choices))
            case .accountSummary: lines = try book.accountSummary(on: to, Self.table(choices))
            case .incomeStatement, .profitAndLoss:
                var options = IncomeStatementOptions()
                (options.table, options.hasIncomeFirst, options.headings, options.totals) = (Self.table(choices), choices.hasIncomeFirst, titled, totalled)
                options.closing = Self.pattern(choices.closing)
                lines = try book.incomeStatement(from: from, to: to, options)
            case .equityStatement:
                var options = EquityStatementOptions()
                (options.accounts, options.closing, options.prices) = (choices.accounts, Self.pattern(choices.closing), Self.table(choices).prices)
                lines = try book.equityStatement(from: from, to: to, options)
            case .cashFlow:
                var options = CashFlowOptions()
                (options.accounts, options.includesChildren) = (choices.accounts, choices.includesChildren)
                lines = try book.cashFlow(from: from, to: to, options)
            case .transactionReport, .generalLedger, .generalJournal, .reconciliationReport, .taxStatement, .register: throw Self.invalid(say("This report lists transactions."))
            case .netWorth, .incomeAndExpenses, .cashFlowChart, .averageBalance, .assetChart, .liabilityChart, .incomeChart, .expenseChart, .balanceForecast, .securities, .priceChart: throw Self.invalid(say("This report is a chart."))
            case .budgetReport, .budgetIncome, .budgetBalance, .budgetFlow, .budgetChart: throw Self.invalid(say("This report is about a budget."))
            case .taxReturn, .scheduleC, .scheduleE, .germanVat: throw Self.invalid(say("This report is about a tax return."))
            case .several: throw Self.invalid(say("This is a page with several reports."))
            case .investments, .investmentGains, .shareLots, .averageCost: throw Self.invalid(say("This report is about shares."))
            case .party, .customerSummary, .receivableAging, .payableAging: throw Self.invalid(say("This report is about customers."))
            case .trialBalance:
                var options = TrialBalanceOptions()
                options.variation = switch choices.trial {
                case .current: .current
                case .beforeAdjusting: .beforeAdjusting
                case .workSheet: .workSheet
                }
                (options.gross, options.incomeSummary) = (choices.gross ?? [], choices.incomeSummary ?? [])
                options.prices = Self.table(choices).prices
                (options.closing, options.adjusting) = (Self.pattern(choices.closing), Self.pattern(choices.adjusting))
                lines = try book.trialBalance(from: from, to: to, options)
            }
        } catch ReportError.tooManyColumns {
            throw Self.invalid(say("That is too many columns. Take longer steps or fewer days."))
        } catch ReportError.badPattern {
            throw Self.invalid(say("The words for closing or adjusting entries are not a valid pattern."))
        }
        // These count other currencies and shares. The rest does not yet.
        guard [.plannedSummary, .balanceSheet, .accountSummary, .incomeStatement, .profitAndLoss, .trialBalance, .equityStatement, .cashFlow].contains(call.report),
              call.report != .equityStatement || choices.accounts == nil else {
            return .init(currency: currency, rows: try lines.map(Self.row), complete: !book.leavesSomeOut(until: to))
        }
        let isOfDays = call.report == .incomeStatement || call.report == .profitAndLoss
        let hasOwn = choices.showsOwnUnits && ![.trialBalance, .equityStatement, .cashFlow].contains(call.report)
        let own = call.report == .plannedSummary ? book.held(planned) : hasOwn ? try book.foreignAmounts(until: to, from: isOfDays ? from : "", closing: isOfDays ? Self.pattern(choices.closing) : nil) : [:]
        var rows: [RunReport.Row] = []
        for line in lines {
            var row = try Self.row(line)
            guard case .account(let id) = line.kind else {
                rows.append(row)
                continue
            }
            if call.report == .accountSummary || call.report == .plannedSummary { row.details = try await details(of: id, choices.details, store) }
            guard let held = own[id], held.amount.num != 0 else {
                rows.append(row)
                continue
            }
            row.own = .init(amount: try Self.decimal(held.amount, held.isCurrency ? Money.parts(of: held.unit) : 10_000), unit: held.unit)
            rows.append(row)
        }
        if call.report == .plannedSummary {
            // It is about what is to come, and not about what is there.
            let ahead = book.hasOtherUnits ? try await store.plannedEntries(from: from, to: to, hasDecimalComma: Self.hasDecimalComma) : []
            return .init(currency: currency, rows: rows, complete: try !ahead.contains(where: \.lacksPrice) && !book.lacksPrices(of: planned, on: to), rates: try rates(choices, book, [to], .nearest))
        }
        let prices = call.report == .cashFlow ? .nearest : Self.table(choices).prices
        return .init(
            currency: currency, rows: rows, complete: try !book.lacksPrices(on: to, prices), hasPrices: book.hasOtherUnits, rates: try rates(choices, book, [to], prices))
    }

    private func details(of id: Guid, _ wanted: Set<ReportChoices.Detail>, _ store: BookStore) async throws -> [RunReport.Row.Detail] {
        guard !wanted.isEmpty else { return [] }
        let known = try await store.details(ofAccount: id)
        return ReportChoices.Detail.allCases.filter(wanted.contains).compactMap { kind in
            let text = switch kind {
            case .code: known.account.code
            case .kind: known.account.accountType
            case .description: known.account.description
            case .notes: known.notes
            }
            return text.isEmpty ? nil : .init(kind: kind, text: text)
        }
    }

    /// What was counted with, for each of these days.
    private func rates(_ choices: ReportChoices, _ book: ReportBook, _ days: [String], _ source: PriceSource) throws -> [RunReport.Rate] {
        guard choices.showsRates else { return [] }
        let found = try days.map { try book.rates(on: $0, source) }
        return try (found.first ?? []).indices.map { index in
            .init(unit: found[0][index].unit, worth: try found.map { day in
                try day[index].worth.map { try Self.shortened($0, atLeast: 2) }
            })
        }
    }

    private func breakdown(_ call: RunReport, of book: ReportBook, in store: BookStore, currency: String) async throws -> RunReport.Reply {
        guard let account = call.choices.accounts?.first else { return .init(currency: currency, rows: [], complete: true) }
        let found: Breakdown
        do {
            found = try book.breakdown(
                of: account, from: call.from.rawValue, to: call.to.rawValue, words: call.choices.words, mostColumns: call.choices.mostColumns,
                details: try await store.transactionDetails(in: [account]))
        } catch ReportError.tooManyColumns {
            throw Self.invalid(say("These touch too many accounts. Take fewer days, or allow more columns under Options."))
        }
        guard !found.rows.isEmpty else { return .init(currency: currency, rows: [], complete: true) }
        let names = book.names()
        func write(_ amounts: [Money?]) throws -> [Amount?] {
            try zip(amounts, found.units).map { amount, unit in try amount.map { try unit?.isCurrency == false ? Self.decimal($0, 10_000) : Self.cents($0) } }
        }
        let rows = try found.rows.map { row in
            guard let day = Day(row.day) else { throw ClientError.badReply }
            return RunReport.Row(kind: .entry(row.transaction, day: day, number: row.number), name: row.description, depth: 0, amounts: try write(row.amounts))
        }
        return .init(
            currency: currency, rows: rows + [.init(kind: .sums, name: "", depth: 0, amounts: try write(found.totals))],
            complete: true, accounts: found.accounts.map { names[$0] ?? "" }, units: found.units.contains { $0 != nil } ? found.units.map { $0?.code ?? currency } : [])
    }

    private func columns(_ call: RunReport, every step: ChartOptions.Step?, of book: ReportBook, currency: String) throws -> RunReport.Reply {
        let (from, to, choices) = (call.from.rawValue, call.to.rawValue, call.choices)
        var options = ColumnOptions()
        (options.levels, options.addsUp, options.showsUnused, options.blanksZeros) = (choices.levels, choices.parents == .total, choices.showsUnused, choices.blanksZeros)
        (options.headings, options.totals) = (Self.parts(without: choices.untitled), Self.parts(without: choices.untotalled))
        (options.isNewestFirst, options.hasWhole) = (choices.isNewestFirst, choices.hasWhole)
        options.mostColumns = 60
        options.prices = Self.table(choices).prices
        func draw(_ book: ReportBook, _ options: ColumnOptions) throws -> ColumnTable {
            if call.report == .balanceSheet { return try book.balanceSheets(from: from, to: to, every: step, options) }
            return try book.incomeStatements(from: from, to: to, every: step, closing: Self.pattern(choices.closing), options)
        }
        if choices.keepsUnits, book.hasOtherUnits {
            let found = try book.eachUnit(options, draw)
            let rows = try found.lines.map { line in
                let row = try Self.row(line.line)
                var told = RunReport.Row(kind: row.kind, name: row.name, depth: max(row.depth - 1, 0), amounts: [])
                told.each = try line.amounts.map { try $0.map { one in
                    let unit = one.unit ?? currency
                    return .init(amount: try Self.decimal(one.amount, one.isCurrency ? Money.parts(of: unit) : 10_000), unit: unit)
                } }
                return told
            }
            return .init(currency: currency, rows: rows, complete: true, columns: try days(found.columns), hasPrices: true)
        }
        let table = try draw(book, options)
        let rows = try table.lines.map(Self.row).map { row in
            // The titles are not above the accounts, but beside them, as with one column.
            RunReport.Row(kind: row.kind, name: row.name, depth: max(row.depth - 1, 0), amounts: row.amounts)
        }
        return .init(currency: currency, rows: rows, complete: try !book.lacksPrices(on: to, options.prices), columns: try days(table.columns), hasPrices: book.hasOtherUnits, rates: try rates(choices, book, table.columns.map(\.to), options.prices))
    }

    private func days(_ columns: [ColumnTable.Column]) throws -> [RunReport.Column] {
        try columns.map { one in
            guard let from = Day(one.from), let to = Day(one.to) else { throw ClientError.badReply }
            return RunReport.Column(from: from, to: to)
        }
    }

    static func table(_ choices: ReportChoices) -> AccountTableOptions {
        var table = AccountTableOptions()
        table.levels = choices.levels
        table.isFlat = choices.isFlat
        table.parents = switch choices.parents {
        case .own: .own
        case .total: .total
        case .hidden: .hidden
        }
        table.hasSubtotals = choices.hasSubtotals
        table.showsUnused = choices.showsUnused
        table.blanksZeros = choices.blanksZeros
        table.prices = source(choices.prices)
        return table
    }

    static func source(_ prices: ReportChoices.Prices) -> PriceSource {
        switch prices {
        case .nearest: .nearest
        case .before: .before
        case .latest: .latest
        case .averageCost: .averageCost
        case .weighted: .weighted
        }
    }

    private static func pattern(_ pattern: ReportChoices.Pattern) -> EntryPattern {
        EntryPattern(pattern.text, isCaseSensitive: pattern.isCaseSensitive, isRegularExpression: pattern.isRegularExpression)
    }

    static func parts(without left: Set<StatementPart>) -> Set<ReportPart> {
        Set(ReportPart.allCases.filter { !left.contains(part($0)) })
    }

    static func part(_ part: ReportPart) -> StatementPart {
        switch part {
        case .assets: .assets
        case .liabilities: .liabilities
        case .equity: .equity
        case .income: .income
        case .expenses: .expenses
        }
    }

    static func row(_ line: ReportLine) throws -> RunReport.Row {
        let kind: RunReport.Row.Kind = switch line.kind {
        case .heading(let part): .heading(self.part(part))
        case .account(let id): .account(id)
        case .subtotal(let id): .subtotal(id)
        case .total(let part): .total(self.part(part))
        case .earnings: .earnings
        case .gains: .gains
        case .liabilitiesAndEquity: .liabilitiesAndEquity
        case .net: .net
        case .sums, .balanced: .sums
        case .capitalBefore: .capitalBefore
        case .capitalAfter: .capitalAfter
        case .investments: .investments
        case .withdrawals: .withdrawals
        case .growth: .growth
        case .moneyIn: .moneyIn
        case .totalIn: .totalIn
        case .moneyOut: .moneyOut
        case .totalOut: .totalOut
        case .difference: .difference
        case .before(let part): .before(self.part(part))
        case .planned(let part): .planned(self.part(part))
        case .earningsBefore: .earningsBefore
        case .earningsPlanned: .earningsPlanned
        case .unplaced: .unplaced
        }
        return .init(kind: kind, name: line.name, depth: line.depth, amounts: try line.amounts.map { try $0.map(cents) })
    }
}
