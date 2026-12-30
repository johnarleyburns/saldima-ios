// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The numbers of the charts.
extension LocalBook {
    func chart(_ call: RunChart) async throws -> RunChart.Reply {
        var reply = try await numbers(call)
        if call.report != .priceChart { reply.hasPrices = try await opened().store.reportBook().hasOtherUnits }
        return reply
    }

    private func numbers(_ call: RunChart) async throws -> RunChart.Reply {
        let store = try opened().store
        var book = try await store.reportBook()
        if call.report == .netWorth || call.report == .incomeAndExpenses { book = book.only(call.choices.accounts) }
        let source = Self.source(call.choices.prices), currency = try await currency(of: store), all = try await Self.withPaths(store.accounts())
        let choices = call.choices, (from, to) = (call.from.rawValue, call.to.rawValue)
        let step = Self.step(choices.step)
        let part: ReportPart
        switch call.report {
        case .netWorth: return try reply(book.netWorth(from: from, to: to, step, source), [:], currency, book, to, source)
        case .incomeAndExpenses: return try reply(book.incomeAndExpenses(from: from, to: to, step, source), [:], currency, book, to, source)
        case .cashFlowChart:
            return try reply(book.cashFlowOverTime(of: choices.accounts ?? Self.all([.assets], all.map(\.account)), from: from, to: to, step, source), [:], currency, book, to, source)
        case .averageBalance:
            let chosen = choices.accounts.map { choices.includesChildren ? book.withChildren($0) : $0 } ?? Self.all([.assets, .liabilities], all.map(\.account))
            return try reply(book.averageBalances(of: chosen, from: from, to: to, step, leavesOutInner: choices.leavesOutInner, source), currency, book, to, source)
        case .securities: return try await securities(call, currency, book, store)
        case .priceChart: return try await prices(call, currency, store)
        case .balanceForecast: return try await forecast(call, step, currency, book, all.map(\.account), store)
        case .assetChart: part = .assets
        case .liabilityChart: part = .liabilities
        case .incomeChart: part = .income
        case .expenseChart: part = .expenses
        default: throw Self.invalid(say("This report is not a chart."))
        }
        let isFlow = part == .income || part == .expenses
        if isFlow, choices.view == .weekdays {
            let sums = try book.weekdays(part, of: choices.accounts.map { choices.includesChildren ? book.withChildren($0) : $0 }, from: from, to: to, source), isEmpty = sums.allSatisfy { $0.num == 0 }
            return .init(
                currency: currency, points: [], series: isEmpty ? [] : [.init(kind: .weekdays, name: "", amounts: try sums.map(Self.cents), shares: [])],
                totals: isEmpty ? [] : [try Self.cents(sums.reduce(.zero, Money.add))], complete: try !book.lacksPrices(on: to, source))
        }
        var options = ChartOptions()
        (options.levels, options.accounts, options.hasLongNames, options.step) = (choices.levels, choices.accounts, choices.hasLongNames, step)
        options.prices = source
        options.maximum = choices.maximum ?? (choices.view == .divided ? 7 : 8)
        options.average = isFlow ? choices.average.map(Self.step) : nil
        options.order = switch choices.order {
        case .amount: .amount
        case .code: .code
        case .name: .name
        }
        let data = try choices.view == .divided ? book.shares(part, from: isFlow ? from : nil, to: to, options) : book.overTime(part, from: from, to: to, options)
        // Two accounts with one name are told apart by what they are in.
        var uses: [String: Int] = [:]
        for line in data.series { if case .account(let id) = line.name, let one = all.first(where: { $0.account.guid == id }) { uses[one.account.name, default: 0] += 1 } }
        let names = Dictionary(uniqueKeysWithValues: all.map { ($0.account.guid, choices.hasLongNames || uses[$0.account.name, default: 0] > 1 ? $0.path : $0.account.name) })
        return try reply(data, names, currency, book, to, source)
    }

    private func reply(_ data: ChartData, _ names: [Guid: String], _ currency: String, _ book: ReportBook, _ to: String, _ prices: PriceSource) throws -> RunChart.Reply {
        func cents(_ amount: Money) throws -> Amount { try Self.decimal(amount, Money.parts(of: currency)) }
        return .init(
            currency: currency,
            points: try data.points.map { point in
                guard let to = Day(point.to) else { throw ClientError.badReply }
                return .init(from: point.from.flatMap(Day.init), to: to)
            },
            series: try data.series.map { line in
                let kind: RunChart.Series.Kind, name: String
                switch line.name {
                case .account(let id): (kind, name) = (.account(id), names[id] ?? "")
                case .part(let part): (kind, name) = (.part(Self.part(part)), "")
                case .unit(let unit): (kind, name) = (.unit, unit.id)
                case .other: (kind, name) = (.other, "")
                case .net: (kind, name) = (.net, "")
                case .moneyIn: (kind, name) = (.moneyIn, "")
                case .moneyOut: (kind, name) = (.moneyOut, "")
                }
                return .init(kind: kind, name: name, amounts: try line.amounts.map(cents), shares: line.shares.map { Double($0.num) / Double($0.denom) })
            },
            totals: try data.totals.map(cents), complete: try !book.lacksPrices(on: to, prices))
    }

    private func reply(_ periods: [BalancePeriod], _ currency: String, _ book: ReportBook, _ to: String, _ prices: PriceSource) throws -> RunChart.Reply {
        func cents(_ amount: Money) throws -> Amount { try Self.decimal(amount, Money.parts(of: currency)) }
        func line(_ kind: RunChart.Series.Kind, _ amount: (BalancePeriod) -> Money) throws -> RunChart.Series {
            .init(kind: kind, name: "", amounts: try periods.map { try cents(amount($0)) }, shares: [])
        }
        return .init(
            currency: currency,
            points: try periods.map { period in
                guard let to = Day(period.to) else { throw ClientError.badReply }
                return .init(from: Day(period.from), to: to)
            },
            series: periods.isEmpty ? [] : [
                try line(.average, \.average), try line(.highest, \.highest), try line(.lowest, \.lowest), try line(.moneyIn, \.gained), try line(.moneyOut, \.lost),
            ],
            totals: try periods.map { try cents($0.average) }, complete: try !book.lacksPrices(on: to, prices))
    }

    private func securities(_ call: RunChart, _ currency: String, _ book: ReportBook, _ store: BookStore) async throws -> RunChart.Reply {
        var options = ChartOptions()
        (options.accounts, options.maximum, options.prices) = (call.choices.accounts, call.choices.maximum ?? 7, Self.source(call.choices.prices))
        options.order = switch call.choices.order {
        case .amount: .amount
        case .code: .code
        case .name: .name
        }
        let known = Dictionary(uniqueKeysWithValues: try await store.unitsInUse().map { ($0.ref, $0.name) }), day = call.to.rawValue
        let data = try book.byUnit(on: day, base: CommodityRef(space: "CURRENCY", id: currency), options, names: known)
        return .init(
            currency: currency, points: [.init(from: nil, to: call.to)],
            series: try data.series.map { line in
                let shares = line.shares.map { Double($0.num) / Double($0.denom) }
                guard case .unit(let unit) = line.name else { return .init(kind: .other, name: "", amounts: try line.amounts.map(Self.cents), shares: shares) }
                let long = known[unit].flatMap { $0.isEmpty ? nil : $0 }
                return .init(kind: .unit, name: call.choices.hasLongNames ? long ?? unit.id : unit.id, amounts: try line.amounts.map(Self.cents), shares: shares)
            },
            totals: try data.totals.map(Self.cents), complete: try !book.lacksPrices(on: day, options.prices))
    }

    private func prices(_ call: RunChart, _ currency: String, _ store: BookStore) async throws -> RunChart.Reply {
        let units = try await store.unitsInUse().map { UnitCard(space: $0.ref.space, code: $0.ref.id, name: $0.name) }, choices = call.choices
        let other = choices.currency ?? UnitCard(space: "CURRENCY", code: currency)
        // Currencies come before shares there.
        let unit = choices.unit ?? units.first { !$0.isCurrency } ?? units.first { $0 != other }
        guard let unit, unit != other else { return .init(currency: other.code, points: [], series: [], totals: [], complete: true, units: units, unit: unit) }
        func ref(_ unit: UnitCard) -> CommodityRef { .init(space: unit.space, id: unit.code) }
        let source: PriceHistorySource = switch choices.quotes {
        case .paid: .paid
        case .mean: .mean
        case .list: .list
        }
        let found = try await store.priceHistory(of: ref(unit), in: ref(other), from: call.from.rawValue, to: call.to.rawValue, source)
        let amounts = try found.map { point in
            guard choices.isTurned else { return try Self.price(point.price) }
            // One dollar in shares is mostly a small part of one.
            let (top, isTooHigh) = point.price.denom.multipliedReportingOverflow(by: 1_000_000)
            guard !isTooHigh else { throw MoneyError.overflow }
            return try Self.price(Money(num: top / point.price.num, denom: 1_000_000))
        }
        return .init(
            currency: choices.isTurned ? unit.code : other.code,
            points: try found.map { point in
                guard let day = Day(point.day) else { throw ClientError.badReply }
                return .init(from: nil, to: day)
            },
            series: found.isEmpty ? [] : [.init(kind: .price, name: "", amounts: amounts, shares: [])], totals: amounts, complete: true, units: units, unit: unit)
    }

    /// With two places, and up to six where it has them.
    private static func price(_ price: Money) throws -> Amount {
        var text = try price.formatted(fraction: 1_000_000)
        while text.hasSuffix("0"), text.split(separator: ".").last.map({ $0.count > 2 }) == true { text.removeLast() }
        guard let amount = Amount(text) else { throw ClientError.badReply }
        return amount
    }

    /// The balance of these accounts with everything that is scheduled.
    private func forecast(
        _ call: RunChart, _ step: ChartOptions.Step, _ currency: String, _ book: ReportBook, _ accounts: [Account], _ store: BookStore
    ) async throws -> RunChart.Reply {
        let choices = call.choices, chosen = choices.accounts ?? Self.all([.assets], accounts)
        let found = try await store.forecast(of: chosen, from: call.from.rawValue, to: call.to.rawValue, step, Self.source(choices.prices), hasDecimalComma: Self.hasDecimalComma)
        let planned = book.hasOtherUnits ? try await store.plannedEntries(from: call.from.rawValue, to: call.to.rawValue, hasDecimalComma: Self.hasDecimalComma) : []
        func line(_ kind: RunChart.Series.Kind, _ amounts: [Money]) throws -> RunChart.Series { .init(kind: kind, name: "", amounts: try amounts.map(Self.cents), shares: []) }
        var series = [try line(.balance, found.map(\.balance))]
        if choices.hasLowest { series.append(try line(.lowest, found.map(\.lowest))) }
        let reserve = try choices.reserve.map { try Money.parse($0.rawValue, in: currency) }
        if let reserve { series.append(try line(.reserve, found.map { _ in reserve })) }
        if let goal = try choices.goal.map({ try Money.add(Money.parse($0.rawValue, in: currency), reserve ?? .zero) }) { series.append(try line(.goal, found.map { _ in goal })) }
        return .init(
            currency: currency,
            points: try found.map { point in
                guard let day = Day(point.day) else { throw ClientError.badReply }
                return .init(from: nil, to: day)
            },
            series: found.isEmpty ? [] : series, totals: try found.map { try Self.cents($0.balance) },
            complete: try !book.lacksPrices(on: call.to.rawValue, Self.source(choices.prices)) && !planned.contains(where: \.lacksPrice))
    }

    /// GnuCash's usual ones: a cash flow is that of the assets, an average balance has the debts too.
    private static func all(_ parts: Set<ReportPart>, _ accounts: [Account]) -> Set<Guid> {
        Set(accounts.filter { ReportPart(accountType: $0.accountType).map(parts.contains) == true }.map(\.guid))
    }

    static func step(_ step: ChartChoices.Step) -> ChartOptions.Step {
        switch step {
        case .day: .day
        case .week: .week
        case .twoWeeks: .twoWeeks
        case .month: .month
        case .quarter: .quarter
        case .halfYear: .halfYear
        case .year: .year
        }
    }
}
